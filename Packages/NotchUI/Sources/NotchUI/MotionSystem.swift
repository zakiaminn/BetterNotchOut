// AppKit provides NSWorkspace, which reports the system Reduce Motion setting.
import AppKit
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides Animation, AnyTransition and withAnimation.
import SwiftUI

/// The kinds of movement the island makes. Each gets its own spring.
public enum MotionKind: String, CaseIterable, Sendable {
    /// The island expanding into the open panel.
    case open
    /// The island collapsing back to the notch.
    case close
    /// The small hover growth before opening.
    case peek
    /// A transient popup appearing or leaving.
    case popup
    /// Content fading in or out inside the island.
    case content
}

/// Animation style presets (LOOK-09): our own tunings of every spring at once.
public enum MotionStyle: String, CaseIterable, Sendable {
    /// The default: a little life when opening, no bounce when closing.
    case balanced
    /// Quicker and firmer.
    case snappy
    /// More overshoot.
    case bouncy
    /// Slower and fully damped.
    case gentle

    /// Multiplies every spring's response (lower is quicker).
    var responseFactor: Double {
        // One factor per style.
        switch self {
        // Unchanged.
        case .balanced: 1
        // About a quarter quicker.
        case .snappy: 0.75
        // Slightly slower, so the bounce reads.
        case .bouncy: 1.1
        // About a third slower.
        case .gentle: 1.35
        }
    }

    /// Adjusts a spring's damping for this style.
    /// - Parameter damping: The nominal damping fraction.
    func damping(_ damping: Double) -> Double {
        // One rule per style.
        switch self {
        // Unchanged.
        case .balanced: damping
        // Firmer, capped at critically damped.
        case .snappy: min(1, damping + 0.06)
        // Bouncier, but never wobbly.
        case .bouncy: max(0.55, damping - 0.18)
        // No overshoot at all.
        case .gentle: 1
        }
    }
}

/// Trackpad feedback the island can play (LOOK-09).
public enum HapticEvent: Sendable {
    /// The island opened or closed.
    case transition
    /// The selected tab changed, or a step was crossed.
    case step
}

/// A spring described the way SwiftUI's `.spring(response:dampingFraction:)` takes it.
public struct SpringSpec: Equatable, Sendable {
    /// Seconds for one oscillation; lower is snappier.
    public var response: Double
    /// 1 means no overshoot; lower values bounce.
    public var dampingFraction: Double

    /// Creates a spring description.
    /// - Parameters:
    ///   - response: Seconds for one oscillation.
    ///   - dampingFraction: How quickly the spring settles (1 = no overshoot).
    public init(response: Double, dampingFraction: Double) {
        // Store the response.
        self.response = response
        // Store the damping.
        self.dampingFraction = dampingFraction
    }
}

/// The one motion system every island transition goes through.
///
/// Centralizing it means Reduce Motion (the system's and the app's own switch), the style preset
/// and the speed multiplier apply everywhere at once. It holds no timers: the only thing it
/// listens to is the system's accessibility-options notification.
@MainActor
@Observable
public final class MotionSystem {
    /// Whether macOS's "Reduce motion" accessibility setting is on.
    public private(set) var systemReduceMotion: Bool
    /// The app's own Reduce Motion switch (LOOK-09).
    public var appReduceMotion = false
    /// Multiplies every animation's speed; 2 is twice as fast (LOOK-09).
    public var speedMultiplier: Double = 1
    /// The animation style preset (LOOK-09).
    public var style: MotionStyle = .balanced
    /// Whether the island plays trackpad haptics (LOOK-09); always silent under Reduce Motion.
    public var hapticsEnabled = false
    /// The allowed speed multipliers' range.
    public static let speedRange: ClosedRange<Double> = 0.5...2

    /// True when either the system or the app asks for reduced motion.
    public var reduceMotion: Bool {
        // Either source is enough to calm everything down.
        systemReduceMotion || appReduceMotion
    }

    /// Reads the current system setting; injectable so tests can fake it.
    @ObservationIgnored private let readSystemReduceMotion: @MainActor () -> Bool
    /// The notification observer token, present only between `start()` and `stop()`.
    @ObservationIgnored private var observer: NSObjectProtocol?

    /// Creates a motion system.
    /// - Parameter readSystemReduceMotion: Returns the system Reduce Motion flag; defaults to NSWorkspace.
    public init(
        readSystemReduceMotion: @escaping @MainActor () -> Bool = {
            // Ask AppKit for the live accessibility setting.
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    ) {
        // Keep the reader for later refreshes.
        self.readSystemReduceMotion = readSystemReduceMotion
        // Read the setting once now.
        self.systemReduceMotion = readSystemReduceMotion()
    }

    /// Starts following changes to the system setting. Safe to call twice.
    public func start() {
        // Don't add a second observer.
        guard observer == nil else { return }
        // Accessibility display changes are posted on the workspace's own notification center.
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // The queue is main, so hopping onto the main actor is safe.
            MainActor.assumeIsolated {
                // Re-read the flag.
                self?.refresh()
            }
        }
        // Pick up any change that happened before start.
        refresh()
    }

    /// Stops following the system setting and removes the observer.
    public func stop() {
        // Nothing to do when not started.
        guard let observer else { return }
        // Remove the observer from the workspace center it was added to.
        NSWorkspace.shared.notificationCenter.removeObserver(observer)
        // Forget the token so start() can run again.
        self.observer = nil
    }

    /// Re-reads the system Reduce Motion flag.
    public func refresh() {
        // Read the latest value.
        let latest = readSystemReduceMotion()
        // Only write on change, so observers don't redraw for nothing.
        if latest != systemReduceMotion {
            // Store the new value.
            systemReduceMotion = latest
        }
    }

    /// The nominal spring for each kind of motion, before speed and Reduce Motion are applied.
    /// - Parameter kind: Which movement.
    public nonisolated static func spring(for kind: MotionKind) -> SpringSpec {
        // Our own tuning: opening has a little life, closing settles without bounce.
        switch kind {
        // Expanding: slight overshoot so it feels physical.
        case .open: SpringSpec(response: 0.42, dampingFraction: 0.8)
        // Collapsing: quick and fully damped.
        case .close: SpringSpec(response: 0.34, dampingFraction: 0.94)
        // Hover growth: short and a touch springy.
        case .peek: SpringSpec(response: 0.28, dampingFraction: 0.74)
        // Popups: between open and close.
        case .popup: SpringSpec(response: 0.36, dampingFraction: 0.82)
        // Content: fast, no overshoot.
        case .content: SpringSpec(response: 0.22, dampingFraction: 1)
        }
    }

    /// The curve for a kind of motion, with the style, speed and Reduce Motion applied.
    ///
    /// The island's outline follows this curve frame by frame; `animation(for:)` is the same
    /// curve as a SwiftUI animation, for everything else.
    /// - Parameter kind: Which movement.
    public func curve(for kind: MotionKind) -> MotionCurve {
        // Never divide by zero or run backwards.
        let speed = max(speedMultiplier, 0.1)
        // Reduced motion: a short ease with no overshoot replaces every spring.
        if reduceMotion {
            // 0.12 s is long enough to follow, short enough not to feel like movement.
            return .ease(duration: 0.12 / speed)
        }
        // Look up the nominal spring, adjusted for the style preset.
        let spec = Self.spring(for: kind, style: style)
        // A faster speed shortens the response; damping stays the same.
        return .spring(SpringSpec(response: spec.response / speed, dampingFraction: spec.dampingFraction))
    }

    /// The animation to use for a kind of motion, with speed and Reduce Motion applied.
    /// - Parameter kind: Which movement.
    public func animation(for kind: MotionKind) -> Animation {
        // The same curve the outline follows.
        switch curve(for: kind) {
        // Reduce Motion's short ease.
        case .ease(let duration): .easeInOut(duration: duration)
        // A spring, already sped up.
        case .spring(let spec): .spring(response: spec.response, dampingFraction: spec.dampingFraction)
        }
    }

    /// The spring for a kind of motion in a style, before speed and Reduce Motion are applied.
    /// - Parameters:
    ///   - kind: Which movement.
    ///   - style: The style preset.
    public nonisolated static func spring(for kind: MotionKind, style: MotionStyle) -> SpringSpec {
        // Start from the nominal spring.
        let base = spring(for: kind)
        // Scale its response and adjust its damping.
        return SpringSpec(
            response: base.response * style.responseFactor, dampingFraction: style.damping(base.dampingFraction))
    }

    /// Whether a haptic would play right now: switched on and motion not reduced.
    public var playsHaptics: Bool {
        // Reduce Motion turns haptics off too (LOOK-09).
        hapticsEnabled && !reduceMotion
    }

    /// Plays trackpad feedback if haptics are on. Only felt while a finger is on a Force Touch trackpad.
    /// - Parameter event: What happened.
    public func playHaptic(_ event: HapticEvent) {
        // Respect the switch and Reduce Motion.
        guard playsHaptics else { return }
        // A gentle tap for transitions, a crisper one for steps.
        let pattern: NSHapticFeedbackManager.FeedbackPattern = event == .transition ? .levelChange : .alignment
        // Play it now rather than at the next screen refresh.
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    /// How island content enters and leaves: a fade, plus a small scale unless motion is reduced.
    public var contentTransition: AnyTransition {
        // Reduced motion keeps only the crossfade.
        if reduceMotion {
            // Opacity only.
            return .opacity
        }
        // Otherwise fade while growing slightly from the top edge.
        return .opacity.combined(with: .scale(scale: 0.96, anchor: .top))
    }

    /// Runs a state change inside the right animation.
    /// - Parameters:
    ///   - kind: Which movement this is.
    ///   - changes: The state mutations to animate.
    public func perform(_ kind: MotionKind, _ changes: () -> Void) {
        // SwiftUI animates whatever the changes touch.
        withAnimation(animation(for: kind)) {
            // Apply the changes so SwiftUI animates them.
            changes()
        }
    }

    /// Runs a state change inside the right animation and calls `completion` once it settles.
    /// - Parameters:
    ///   - kind: Which movement this is.
    ///   - changes: The state mutations to animate.
    ///   - completion: Called on the main actor when the animation is logically complete.
    public func perform(
        _ kind: MotionKind,
        _ changes: () -> Void,
        completion: @escaping @MainActor () -> Void
    ) {
        // SwiftUI's completion-aware withAnimation (macOS 14+).
        withAnimation(animation(for: kind), completionCriteria: .logicallyComplete) {
            // Apply the changes so SwiftUI animates them.
            changes()
        } completion: {
            // Completion runs on the main thread; report it back on the main actor.
            MainActor.assumeIsolated {
                // Tell the caller the motion has settled.
                completion()
            }
        }
    }
}
