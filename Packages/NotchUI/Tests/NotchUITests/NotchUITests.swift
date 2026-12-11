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
}
