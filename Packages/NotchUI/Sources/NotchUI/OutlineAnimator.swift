// Observation provides the @Observable macro.
import Observation
// SwiftUI provides Spring, UnitCurve and VectorArithmetic.
import SwiftUI

/// The island's outline in points: its size and its corner radii.
///
/// It's a vector, so one spring moves all four numbers together.
public struct IslandOutline: VectorArithmetic, Sendable {
    /// Full width, flares included.
    public var width: CGFloat
    /// Height from the top edge.
    public var height: CGFloat
    /// Radius of the top corners: the flares, or a pill's rounding.
    public var topRadius: CGFloat
    /// Radius of the bottom corners.
    public var bottomRadius: CGFloat

    /// Creates an outline.
    /// - Parameters:
    ///   - width: Full width, flares included.
    ///   - height: Height from the top edge.
    ///   - topRadius: Radius of the top corners.
    ///   - bottomRadius: Radius of the bottom corners.
    public init(width: CGFloat, height: CGFloat, topRadius: CGFloat, bottomRadius: CGFloat) {
        // Store the width.
        self.width = width
        // Store the height.
        self.height = height
        // Store the top radius.
        self.topRadius = topRadius
        // Store the bottom radius.
        self.bottomRadius = bottomRadius
    }

    /// The width and height together.
    public var size: CGSize {
        // Just the first two numbers.
        CGSize(width: width, height: height)
    }

    /// The largest of the four numbers, ignoring sign; used to tell when a movement has settled.
    var largestMagnitude: CGFloat {
        // Compare the absolute values.
        Swift.max(abs(width), abs(height), abs(topRadius), abs(bottomRadius))
    }

    /// All four numbers at zero.
    public static var zero: IslandOutline {
        // A zero-sized, square outline.
        IslandOutline(width: 0, height: 0, topRadius: 0, bottomRadius: 0)
    }

    /// Adds two outlines number by number.
    /// - Parameters:
    ///   - lhs: The first outline.
    ///   - rhs: The second outline.
    public static func + (lhs: IslandOutline, rhs: IslandOutline) -> IslandOutline {
        // Component-wise sum.
        IslandOutline(
            width: lhs.width + rhs.width, height: lhs.height + rhs.height, topRadius: lhs.topRadius + rhs.topRadius,
            bottomRadius: lhs.bottomRadius + rhs.bottomRadius)
    }

    /// Subtracts one outline from another number by number.
    /// - Parameters:
    ///   - lhs: The outline to subtract from.
    ///   - rhs: The outline to subtract.
    public static func - (lhs: IslandOutline, rhs: IslandOutline) -> IslandOutline {
        // Component-wise difference.
        IslandOutline(
            width: lhs.width - rhs.width, height: lhs.height - rhs.height, topRadius: lhs.topRadius - rhs.topRadius,
            bottomRadius: lhs.bottomRadius - rhs.bottomRadius)
    }

    /// Multiplies every number by a factor.
    /// - Parameter rhs: The factor.
    public mutating func scale(by rhs: Double) {
        // The factor as a CGFloat.
        let factor = CGFloat(rhs)
        // Scale the width.
        width *= factor
        // Scale the height.
        height *= factor
        // Scale the top radius.
        topRadius *= factor
        // Scale the bottom radius.
        bottomRadius *= factor
    }

    /// The sum of the squares of the four numbers.
    public var magnitudeSquared: Double {
        // Dot product with itself.
        Double(width * width + height * height + topRadius * topRadius + bottomRadius * bottomRadius)
    }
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
public protocol OutlineFrameSource: AnyObject {
    /// The current time, in seconds, on the same clock as the frame times passed to `start`.
    var now: TimeInterval { get }
    /// Starts calling `tick` once per refresh with the time that refresh's frame will appear.
    /// - Parameter tick: Receives each frame's target time.
    func start(_ tick: @escaping @MainActor (_ frameTime: TimeInterval) -> Void)
    /// Stops the calls until the next `start`.
    func stop()
}

/// Moves the island's outline toward a target, one screen refresh at a time.
///
/// SwiftUI's own animations sample a spring at uneven moments, so the outline's steps zig-zag
/// from frame to frame (see `docs/perf/m1.md`). Here every frame evaluates the spring at the time
/// that frame will reach the screen, so the steps are even. A new target picks up from the current
/// position and velocity, so an interrupted movement carries its momentum. Frames are requested
/// only while something moves: a resting island costs nothing.
@MainActor
@Observable
public final class OutlineAnimator {
    /// The outline to draw now.
    public private(set) var current: IslandOutline
    /// Where the outline is heading.
    @ObservationIgnored public private(set) var target: IslandOutline
    /// Supplies frame times; without one every change lands at once (as in tests).
    @ObservationIgnored public var frameSource: (any OutlineFrameSource)? {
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
    @ObservationIgnored private var movement: Movement?
    /// Called once the movement in progress lands.
    @ObservationIgnored private var completion: (@MainActor () -> Void)?
    /// Whether the frame source is calling back.
    @ObservationIgnored private var isTicking = false

    /// How close every number must be to its target, in points, to count as landed.
    nonisolated static let positionTolerance: CGFloat = 0.25
    /// How slow every number must be moving, in points per second, to count as landed.
    nonisolated static let speedTolerance: CGFloat = 10
    /// No movement runs longer than this, in seconds, whatever its curve says.
    nonisolated static let longestMovement: TimeInterval = 10

    /// Creates an animator resting on an outline.
    /// - Parameter outline: Where the outline starts.
    public init(outline: IslandOutline) {
        // Draw it there.
        current = outline
        // And keep it there.
        target = outline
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
    ///   - completion: Called once the outline lands; dropped if another `animate` or `jump` replaces this one.
    public func animate(
        to newTarget: IslandOutline, curve: MotionCurve, completion: (@MainActor () -> Void)? = nil
    ) {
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
        // Where the outline is right now, and how fast it's moving.
        let start = movement.map { $0.value(at: now) } ?? current
        // A movement in flight hands its velocity on; a resting outline starts still.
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

    /// Moves to an outline at once, ending any movement in progress.
    ///
    /// A movement this cuts short counts as landed: its completion runs.
    /// - Parameter outline: Where to be.
    public func jump(to outline: IslandOutline) {
        // Aim there.
        target = outline
        // Land the movement in progress there, if any.
        if movement != nil {
            // Same path as a natural landing.
            finish()
        } else if current != outline {
            // Only write a real change, so the view doesn't redraw for nothing.
            current = outline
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
        // Where the curve puts the outline at that time.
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

/// One movement of the outline: where from, where to, how, and when it began.
private struct Movement {
    /// The outline when the movement began.
    let from: IslandOutline
    /// The target.
    let to: IslandOutline
    /// The velocity carried over from an interrupted movement, in points per second.
    let initialVelocity: IslandOutline
    /// The easing.
    let curve: MotionCurve
    /// When it began, on the frame source's clock.
    let startTime: TimeInterval

    /// The outline at a moment.
    /// - Parameter time: A time on the frame source's clock.
    func value(at time: TimeInterval) -> IslandOutline {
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

    /// The outline's velocity at a moment, in points per second.
    /// - Parameter time: A time on the frame source's clock.
    func velocity(at time: TimeInterval) -> IslandOutline {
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

    /// Whether the outline has landed by a moment.
    /// - Parameter time: A time on the frame source's clock.
    func hasLanded(at time: TimeInterval) -> Bool {
        // Seconds since the start.
        let elapsed = time - startTime
        // A safety net against a curve that never settles.
        if elapsed >= OutlineAnimator.longestMovement { return true }
        // Each curve ends differently.
        switch curve {
        case .spring:
            // Still far from the target.
            if (to - value(at: time)).largestMagnitude > OutlineAnimator.positionTolerance { return false }
            // Close and nearly still.
            return velocity(at: time).largestMagnitude <= OutlineAnimator.speedTolerance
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
