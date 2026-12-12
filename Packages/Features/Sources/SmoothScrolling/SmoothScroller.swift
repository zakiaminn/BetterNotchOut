import CoreGraphics
import Dispatch
import Foundation
import NotchKit
import SystemBridge
import os

/// What the tap's thread needs to decide about a wheel event, kept current by the main actor.
struct ScrollPolicy: Sendable, Equatable {
    /// Points per wheel line.
    var pointsPerLine: Double = 40
    /// Apps (by process) whose wheel events pass untouched.
    var excluded: Set<pid_t> = []
    /// The app in front, for events without a target process.
    var frontmost: pid_t = 0

    /// How far a wheel event should glide, or nil when it should pass untouched.
    /// - Parameter event: The event.
    /// - Returns: Vertical and horizontal points (positive shows what's above or to the left).
    func glide(for event: TapEvent) -> (dy: Double, dx: Double)? {
        // Only scrolls.
        guard event.type == .scrollWheel else { return nil }
        // Trackpads, Magic Mouse and smoothed scrolls are already smooth.
        guard !event.isContinuous else { return nil }
        // Our own posted steps.
        guard event.userData != ScrollPoster.marker else { return nil }
        // Modified scrolls (zooming, sideways with Shift) are left to the system.
        guard event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty else {
            return nil
        }
        // The app it's for.
        let target = event.targetProcessID != 0 ? event.targetProcessID : frontmost
        // Excluded apps and games.
        guard !excluded.contains(target) else { return nil }
        // Lines (fractional with the system's acceleration), or points for wheels that only report those.
        let lines = event.scrollLines != 0 ? event.scrollLines : event.scrollPoints / 10
        // Sideways lines.
        let linesX = event.scrollLinesX != 0 ? event.scrollLinesX : event.scrollPointsX / 10
        // Nothing to move.
        guard lines != 0 || linesX != 0 else { return nil }
        // In points.
        return (lines * pointsPerLine, linesX * pointsPerLine)
    }
}

/// Turns wheel notches into a trackpad-like glide: each notch adds distance, and every frame posts
/// a share of what's left, so the movement eases out.
///
/// All state lives on one serial queue (`queue`); every method hops onto it. Frames come from a
/// timer on that queue only while something is left to move.
final class SmoothScroller: @unchecked Sendable {
    /// Frames per second.
    static let frameRate = 120.0

    /// Where the state lives.
    private let queue = DispatchQueue(label: "smooth-scroller", qos: .userInteractive)
    /// Posts one step.
    private let post: @Sendable (_ dy: Double, _ dx: Double) -> Void
    /// Whether to run a real timer (tests step by hand).
    private let usesTimer: Bool
    /// The share of what's left posted each frame.
    private var share = 0.2
    /// Vertical points still to move.
    private var remainingY = 0.0
    /// Horizontal points still to move.
    private var remainingX = 0.0
    /// Fractions of a point not yet posted.
    private var carryY = 0.0
    /// Likewise, sideways.
    private var carryX = 0.0
    /// The frame timer, while moving.
    private var timer: DispatchSourceTimer?

    /// Creates a scroller.
    /// - Parameters:
    ///   - usesTimer: Whether frames come from a real timer.
    ///   - post: Posts one step.
    init(usesTimer: Bool = true, post: @escaping @Sendable (_ dy: Double, _ dx: Double) -> Void) {
        // Kept.
        self.usesTimer = usesTimer
        // Kept.
        self.post = post
    }

    /// Sets how much of what's left each frame posts (smaller is smoother and longer).
    /// - Parameter share: Between 0.05 and 1.
    func setShare(_ share: Double) {
        // On the queue.
        queue.async { self.share = min(1, max(0.05, share)) }
    }

    /// Adds a notch's distance.
    /// - Parameters:
    ///   - dy: Vertical points.
    ///   - dx: Horizontal points.
    func add(dy: Double, dx: Double) {
        // On the queue.
        queue.async {
            // A turn the other way stops the old glide instead of fighting it.
            self.remainingY = (dy != 0 && self.remainingY * dy < 0) ? dy : self.remainingY + dy
            // Likewise sideways.
            self.remainingX = (dx != 0 && self.remainingX * dx < 0) ? dx : self.remainingX + dx
            // Frames run.
            self.startTimer()
        }
    }

    /// Stops any glide at once.
    func cancel() {
        // On the queue.
        queue.async {
            // Nothing left.
            self.remainingY = 0
            // Nothing left.
            self.remainingX = 0
            // No carry.
            self.carryY = 0
            // No carry.
            self.carryX = 0
            // Frames stop.
            self.stopTimer()
        }
    }

    /// Runs one frame now (tests) and waits for it.
    /// - Returns: Whether anything is still left to move.
    @discardableResult
    func stepNow() -> Bool {
        // On the queue, waiting.
        queue.sync {
            // One frame.
            frame()
            // Still moving.
            return isMoving
        }
    }

    /// Whether anything is left to move; read on the queue.
    private var isMoving: Bool {
        // Either axis.
        abs(remainingY) >= 0.5 || abs(remainingX) >= 0.5
    }

    /// Starts the frame timer if it isn't running; on the queue.
    private func startTimer() {
        // Tests step by hand; already running.
        guard usesTimer, timer == nil else { return }
        // A timer on this queue.
        let timer = DispatchSource.makeTimerSource(queue: queue)
        // Every frame, with a little leeway.
        timer.schedule(deadline: .now(), repeating: 1 / Self.frameRate, leeway: .microseconds(500))
        // Each frame.
        timer.setEventHandler { [weak self] in self?.frame() }
        // Running.
        timer.resume()
        // Kept.
        self.timer = timer
    }

    /// Stops the frame timer; on the queue.
    private func stopTimer() {
        // Cancelled.
        timer?.cancel()
        // Forgotten.
        timer = nil
    }

    /// Posts one frame's share; on the queue.
    private func frame() {
        // Done: the rest goes out and frames stop.
        guard isMoving else {
            // Whatever whole points remain.
            let lastY = (remainingY + carryY).rounded()
            // Likewise sideways.
            let lastX = (remainingX + carryX).rounded()
            // Posted if any.
            if lastY != 0 || lastX != 0 { post(lastY, lastX) }
            // Cleared.
            remainingY = 0
            // Cleared.
            remainingX = 0
            // Cleared.
            carryY = 0
            // Cleared.
            carryX = 0
            // Stopped.
            stopTimer()
            // Done.
            return
        }
        // This frame's share, plus what was left over.
        let stepY = remainingY * share
        // Sideways.
        let stepX = remainingX * share
        // Moved off what's left.
        remainingY -= stepY
        // Sideways.
        remainingX -= stepX
        // With the carry, in whole points.
        let wantY = stepY + carryY
        // Sideways.
        let wantX = stepX + carryX
        // Whole points now.
        let wholeY = wantY.rounded(.towardZero)
        // Sideways.
        let wholeX = wantX.rounded(.towardZero)
        // The rest carries.
        carryY = wantY - wholeY
        // Sideways.
        carryX = wantX - wholeX
        // Posted if any.
        if wholeY != 0 || wholeX != 0 { post(wholeY, wholeX) }
    }
}

/// The policy, shared with the tap's thread behind a lock.
final class ScrollPolicyBox: Sendable {
    /// The policy.
    private let policy = OSAllocatedUnfairLock(initialState: ScrollPolicy())

    /// The current policy.
    var current: ScrollPolicy {
        // Copied out.
        policy.withLock { $0 }
    }

    /// Changes the policy.
    /// - Parameter change: The change.
    func update(_ change: @Sendable (inout ScrollPolicy) -> Void) {
        // Under the lock.
        policy.withLock { change(&$0) }
    }
}
