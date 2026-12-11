// SwiftUI provides CGRect and the Shape API under test.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchUI

/// A mutable box the fake Reduce Motion reader can read from after the test changes it.
@MainActor
final class FakeSystemSetting {
    /// The value the fake reports.
    var isOn = false
}

/// A frame source the tests step by hand.
@MainActor
final class ManualFrameSource: FrameSource {
    /// The fake clock, in seconds.
    var now: TimeInterval = 100
    /// The callback while started.
    private(set) var tick: (@MainActor (TimeInterval) -> Void)?
    /// How many times `start` was called.
    private(set) var startCount = 0

    /// Remembers the callback.
    func start(_ tick: @escaping @MainActor (TimeInterval) -> Void) {
        // Keep it.
        self.tick = tick
        // Count it.
        startCount += 1
    }

    /// Forgets the callback.
    func stop() {
        // Nothing fires any more.
        tick = nil
    }

    /// Whether frames are being requested.
    var isRunning: Bool {
        // A stored callback means started.
        tick != nil
    }

    /// Moves the clock on by one 120 Hz refresh and delivers that frame.
    func step() {
        // One refresh later.
        now += 1.0 / 120
        // Deliver it, if anyone's listening.
        tick?(now)
    }
}

/// Tests for the motion system and the island outline.
@MainActor
@Suite("NotchUI")
struct NotchUITests {
    /// Reduce Motion follows the injected system reader and the app switch.
    @Test func reduceMotionCombinesSystemAndApp() {
        // A fake system setting we can flip.
        let setting = FakeSystemSetting()
        // A motion system reading the fake.
        let motion = MotionSystem(readSystemReduceMotion: { setting.isOn })
        // Nothing is reduced yet.
        #expect(motion.reduceMotion == false)
        // Turn the system setting on and refresh.
        setting.isOn = true
        // Re-read the fake.
        motion.refresh()
        // The system flag alone is enough.
        #expect(motion.reduceMotion)
        // Turn the system setting off again.
        setting.isOn = false
        // Re-read the fake.
        motion.refresh()
        // Turn on the app's own switch instead.
        motion.appReduceMotion = true
        // The app switch alone is enough too.
        #expect(motion.reduceMotion)
    }

    /// Reduce Motion swaps springs for a short ease, scaled by the speed multiplier.
    @Test func reduceMotionReplacesSprings() {
        // A motion system that always reports reduced motion.
        let motion = MotionSystem(readSystemReduceMotion: { true })
        // Every kind gets the same short ease.
        #expect(motion.animation(for: .open) == .easeInOut(duration: 0.12))
        // Doubling the speed halves the duration.
        motion.speedMultiplier = 2
        // The ease is now 0.06 s.
        #expect(motion.animation(for: .close) == .easeInOut(duration: 0.06))
    }

    /// Without Reduce Motion each kind gets its own spring, sped up by the multiplier.
    @Test func springsHonorSpeed() {
        // A motion system with Reduce Motion off.
        let motion = MotionSystem(readSystemReduceMotion: { false })
        // The nominal open spring.
        let spec = MotionSystem.spring(for: .open)
        // At normal speed the animation matches the nominal spring.
        #expect(motion.animation(for: .open) == .spring(response: spec.response, dampingFraction: spec.dampingFraction))
        // Double the speed.
        motion.speedMultiplier = 2
        // The response halves; damping stays.
        #expect(
            motion.animation(for: .open) == .spring(response: spec.response / 2, dampingFraction: spec.dampingFraction))
    }

    /// The outline stays inside its frame and spans the full width at the top edge.
    @Test func shapeFitsItsFrame() {
        // A frame the size of an open panel.
        let rect = CGRect(x: 0, y: 0, width: 600, height: 220)
        // The open-state outline.
        let path = IslandShape(topCornerRadius: 12, bottomCornerRadius: 28).path(in: rect)
        // The outline never leaves its frame.
        #expect(rect.insetBy(dx: -0.5, dy: -0.5).contains(path.boundingRect))
        // The middle of the panel is filled.
        #expect(path.contains(CGPoint(x: 300, y: 110)))
        // The flare leaves the area just below the top-left corner empty.
        #expect(path.contains(CGPoint(x: 2, y: 20)) == false)
    }

    /// A closed and an open outline, roughly the island's own.
    static let closed = IslandOutline(width: 232, height: 38, topRadius: 6, bottomRadius: 10)
    /// The open outline.
    static let open = IslandOutline(width: 604, height: 214, topRadius: 12, bottomRadius: 28)

    /// The curve matches the SwiftUI animation: style, speed and Reduce Motion included.
    @Test func curveMatchesAnimation() {
        // Reduce Motion off.
        let motion = MotionSystem(readSystemReduceMotion: { false })
        // Twice as fast.
        motion.speedMultiplier = 2
        // The open spring with half the response.
        let spec = MotionSystem.spring(for: .open)
        // The curve carries the sped-up spring.
        #expect(
            motion.curve(for: .open)
                == .spring(SpringSpec(response: spec.response / 2, dampingFraction: spec.dampingFraction)))
        // Reduce Motion on.
        motion.appReduceMotion = true
        // The curve becomes the short ease.
        #expect(motion.curve(for: .open) == .ease(duration: 0.06))
    }

    /// Content grows from 96 % as it appears, and stays full size under Reduce Motion.
    @Test func contentScaleFollowsPresence() {
        // Reduce Motion off.
        let motion = MotionSystem(readSystemReduceMotion: { false })
        // Gone: 96 %.
        #expect(motion.contentScale(at: 0) == 0.96)
        // Fully shown: full size.
        #expect(motion.contentScale(at: 1) == 1)
        // A spring's overshoot doesn't grow it past full size.
        #expect(motion.contentScale(at: 1.05) == 1)
        // Reduce Motion on.
        motion.appReduceMotion = true
        // Only the fade remains.
        #expect(motion.contentScale(at: 0) == 1)
    }

    /// The resting pill stays black unless it matches the panel; the panel shows the custom look.
    @Test func backgroundBlendsTowardTheCustomLook() {
        // A glass theme the pill doesn't match.
        var theme = IslandTheme()
        // Glass.
        theme.material = .glass
        // The outline.
        let shape = IslandShape(topCornerRadius: 6, bottomCornerRadius: 10)
        // Resting: plain black.
        #expect(IslandBackground(theme: theme, shape: shape, expansion: 0).customStrength == 0)
        // Half way open: half the custom look.
        #expect(IslandBackground(theme: theme, shape: shape, expansion: 0.5).customStrength == 0.5)
        // A spring's overshoot is clamped.
        #expect(IslandBackground(theme: theme, shape: shape, expansion: 1.04).customStrength == 1)
        // A pill that matches the panel always shows the custom look.
        theme.pillMatchesPanel = true
        // Even at rest.
        #expect(IslandBackground(theme: theme, shape: shape, expansion: 0).customStrength == 1)
    }

    /// Without a frame source a change lands at once and reports it straight away.
    @Test func outlineLandsAtOnceWithoutFrames() {
        // An animator at rest on the closed outline.
        let animator = FrameAnimator(Self.closed)
        // Whether the completion ran.
        var landed = false
        // Ask for the open outline.
        animator.animate(to: Self.open, curve: .spring(SpringSpec(response: 0.4, dampingFraction: 0.8))) {
            // Record it.
            landed = true
        }
        // It's there already.
        #expect(animator.current == Self.open)
        // And said so.
        #expect(landed)
        // Nothing is left moving.
        #expect(animator.isMoving == false)
    }

    /// A spring moves on every frame, lands exactly on the target, then stops asking for frames.
    @Test func outlineSpringLandsOnTarget() {
        // A frame source stepped by hand.
        let frames = ManualFrameSource()
        // An animator at rest on the closed outline.
        let animator = FrameAnimator(Self.closed)
        // Attach the frames.
        animator.frameSource = frames
        // How many times the completion ran.
        var landings = 0
        // Open with the nominal open spring.
        animator.animate(to: Self.open, curve: .spring(SpringSpec(response: 0.42, dampingFraction: 0.8))) {
            // Count it.
            landings += 1
        }
        // Nothing has moved before the first frame.
        #expect(animator.current == Self.closed)
        // Frames are requested.
        #expect(frames.isRunning)
        // The previous frame's width.
        var previousWidth = animator.current.width
        // Frames in which the width didn't change while still far off.
        var stalls = 0
        // Up to two seconds of frames.
        for _ in 0..<240 where frames.isRunning {
            // One refresh.
            frames.step()
            // Still growing and more than a point away, yet no change, counts as a stall.
            if animator.current.width == previousWidth && Self.open.width - animator.current.width > 1 { stalls += 1 }
            // Remember this frame.
            previousWidth = animator.current.width
        }
        // It got there.
        #expect(animator.current == Self.open)
        // Every frame moved while it had a way to go.
        #expect(stalls == 0)
        // It reported landing once.
        #expect(landings == 1)
        // And stopped asking for frames.
        #expect(frames.isRunning == false)
    }

    /// A new target mid-flight carries the current momentum instead of starting from rest.
    @Test func outlineRetargetKeepsVelocity() {
        // A frame source stepped by hand.
        let frames = ManualFrameSource()
        // An animator at rest on the closed outline.
        let animator = FrameAnimator(Self.closed)
        // Attach the frames.
        animator.frameSource = frames
        // A firm spring.
        let curve = MotionCurve.spring(SpringSpec(response: 0.34, dampingFraction: 0.94))
        // Start opening.
        animator.animate(to: Self.open, curve: curve)
        // A twelfth of a second of growth.
        for _ in 0..<10 { frames.step() }
        // The width when the user changes their mind.
        let turnaround = animator.current.width
        // Head back to closed.
        animator.animate(to: Self.closed, curve: curve)
        // One more frame.
        frames.step()
        // The momentum still carries it outward for a moment rather than snapping back.
        #expect(animator.current.width > turnaround)
    }

    /// Reduce Motion's ease is halfway at half time and done on time.
    @Test func outlineEaseKeepsTime() {
        // A frame source stepped by hand.
        let frames = ManualFrameSource()
        // An animator at rest on the closed outline.
        let animator = FrameAnimator(Self.closed)
        // Attach the frames.
        animator.frameSource = frames
        // The 0.1 s ease (12 frames at 120 Hz).
        animator.animate(to: Self.open, curve: .ease(duration: 0.1))
        // Half of it.
        for _ in 0..<6 { frames.step() }
        // A symmetric ease is halfway at half time.
        #expect(abs(animator.current.width - (Self.closed.width + Self.open.width) / 2) < 0.5)
        // The other half.
        for _ in 0..<6 { frames.step() }
        // It's there.
        #expect(animator.current == Self.open)
        // And no longer asking for frames.
        #expect(frames.isRunning == false)
    }

    /// A jump lands the movement in progress, and a new frame source picks up a movement mid-way.
    @Test func outlineJumpAndSourceSwap() {
        // A frame source stepped by hand.
        let frames = ManualFrameSource()
        // An animator at rest on the closed outline.
        let animator = FrameAnimator(Self.closed)
        // Attach the frames.
        animator.frameSource = frames
        // Whether the completion ran.
        var landed = false
        // Start opening.
        animator.animate(to: Self.open, curve: .ease(duration: 0.5)) {
            // Record it.
            landed = true
        }
        // A few frames in.
        for _ in 0..<3 { frames.step() }
        // A second source takes over.
        let other = ManualFrameSource()
        // Swap.
        animator.frameSource = other
        // The first one went quiet.
        #expect(frames.isRunning == false)
        // The second one is asked for frames.
        #expect(other.isRunning)
        // Jump straight to a new outline.
        animator.jump(to: Self.closed)
        // It's there.
        #expect(animator.current == Self.closed)
        // The cut-short movement counted as landed.
        #expect(landed)
        // Nothing moves any more.
        #expect(other.isRunning == false)
    }
}
