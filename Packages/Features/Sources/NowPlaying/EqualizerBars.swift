// AppKit provides NSView and NSColor.
import AppKit
// QuartzCore provides CALayer and the animations.
import QuartzCore
// SwiftUI provides NSViewRepresentable.
import SwiftUI

/// Bouncing bars beside the notch while music plays (MUS-01).
///
/// The bars are Core Animation layers with repeating animations, so the window server draws every
/// frame and the app itself stays idle while they move. They stop (flat bars) when paused, under
/// Reduce Motion and in Low Power Mode (PRD §6 rule 5).
struct EqualizerBars: NSViewRepresentable {
    /// Whether the bars move.
    let isAnimating: Bool
    /// Their color.
    let color: NSColor
    /// How many bars.
    var barCount = 4
    /// Reduce Motion, from the environment.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Creates the layer-backed view.
    /// - Parameter context: SwiftUI's context.
    func makeNSView(context: Context) -> EqualizerBarsView {
        // A view with its bars.
        EqualizerBarsView(barCount: barCount)
    }

    /// Applies the color and whether to move.
    /// - Parameters:
    ///   - view: The view.
    ///   - context: SwiftUI's context.
    func updateNSView(_ view: EqualizerBarsView, context: Context) {
        // Moving while playing, unless Reduce Motion is on; the view adds Low Power Mode itself,
        // because it can change without SwiftUI updating this view.
        view.update(color: color, animating: isAnimating && !reduceMotion)
    }
}

/// The layers behind `EqualizerBars`.
final class EqualizerBarsView: NSView {
    /// One layer per bar.
    private var bars: [CALayer] = []
    /// Whether the animations are installed.
    private var isAnimating = false
    /// Whether SwiftUI wants the bars moving (playing, no Reduce Motion).
    private var wantsAnimation = false
    /// The Low Power Mode observer, once installed.
    private var powerObserver: NSObjectProtocol?
    /// Heights from the system's audio while the live visualizer runs (MUS-07); nil for the
    /// bars' own rhythm.
    private var liveLevels: [Float]?
    /// The live feed subscription.
    private var feedID: UUID?
    /// The resting height of a still bar, as a fraction of the full height.
    private static let restingScale: CGFloat = 0.3

    /// Creates the view with its bars.
    /// - Parameter barCount: How many bars.
    init(barCount: Int) {
        // A zero frame; SwiftUI sizes it.
        super.init(frame: .zero)
        // Layer-backed, so the bars are layers.
        wantsLayer = true
        // One layer per bar.
        for _ in 0..<barCount {
            // A plain layer.
            let bar = CALayer()
            // Grow from the bottom.
            bar.anchorPoint = CGPoint(x: 0.5, y: 0)
            // Start still and low.
            bar.transform = CATransform3DMakeScale(1, Self.restingScale, 1)
            // Add it.
            layer?.addSublayer(bar)
            // Keep it.
            bars.append(bar)
        }
    }

    /// Watches Low Power Mode, once, so the bars stop or start when it changes mid-song.
    private func observePowerState() {
        // Already watching.
        guard powerObserver == nil else { return }
        // Delivered on the main queue.
        powerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            // The main queue is the main actor's.
            MainActor.assumeIsolated {
                // Re-check.
                self?.applyAnimation()
            }
        }
    }

    /// Stops watching the power state and the live feed.
    isolated deinit {
        // Remove the observer.
        if let powerObserver { NotificationCenter.default.removeObserver(powerObserver) }
        // Leave the feed.
        if let feedID { SpectrumFeed.shared.unsubscribe(feedID) }
    }

    /// Follows the live feed once: heights while it runs, the rhythm when it stops.
    private func followFeed() {
        // Already following.
        guard feedID == nil else { return }
        // Each update.
        feedID = SpectrumFeed.shared.subscribe { [weak self] levels in
            // Gone.
            guard let self else { return }
            // Whether live heights started or stopped.
            let switched = (levels == nil) != (liveLevels == nil)
            // Keep them.
            liveLevels = levels
            // Switching between live and rhythm restarts the motion.
            if switched { isAnimating = false }
            // Apply.
            applyAnimation()
        }
    }

    /// Not used: the view is only made in code.
    required init?(coder: NSCoder) {
        // Unsupported.
        nil
    }

    /// Bars are drawn bottom-up.
    override var isFlipped: Bool {
        // Not flipped: y grows upward, so anchor (0.5, 0) is the bottom.
        false
    }

    /// Lays the bars out side by side.
    override func layout() {
        // The default layout first.
        super.layout()
        // Nothing to place.
        guard !bars.isEmpty else { return }
        // A gap the size of half a bar between bars.
        let width = bounds.width / (CGFloat(bars.count) * 1.5 - 0.5)
        // No implicit animations while placing.
        CATransaction.begin()
        // Turn them off.
        CATransaction.setDisableActions(true)
        // Place each bar.
        for (index, bar) in bars.enumerated() {
            // Full height; the scale animation does the bouncing.
            bar.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height)
            // Bottom-center of its slot.
            bar.position = CGPoint(x: CGFloat(index) * width * 1.5 + width / 2, y: 0)
            // Rounded ends.
            bar.cornerRadius = width / 2
        }
        // Apply.
        CATransaction.commit()
    }

    /// Sets the color and starts or stops the motion.
    /// - Parameters:
    ///   - color: The bars' color.
    ///   - animating: Whether they move.
    func update(color: NSColor, animating: Bool) {
        // Remember what SwiftUI asked for, for power changes later.
        wantsAnimation = animating
        // Follow the power state from now on.
        observePowerState()
        // And the live feed.
        followFeed()
        // No implicit fades for the color.
        CATransaction.begin()
        // Turn them off.
        CATransaction.setDisableActions(true)
        // Color every bar.
        for bar in bars {
            // The fill.
            bar.backgroundColor = color.cgColor
        }
        // Apply.
        CATransaction.commit()
        // Apply it, minus Low Power Mode.
        applyAnimation()
    }

    /// Starts or stops the bounce to match what SwiftUI asked for and Low Power Mode.
    private func applyAnimation() {
        // Never in Low Power Mode.
        let animating = wantsAnimation && !ProcessInfo.processInfo.isLowPowerModeEnabled
        // Live heights replace the rhythm.
        if animating, let liveLevels {
            // Show them.
            showLive(liveLevels)
            // Done.
            return
        }
        // Still or bouncing: start from the resting height, in case live heights were showing.
        if !animating || !isAnimating { rest() }
        // Nothing else changed.
        guard animating != isAnimating else { return }
        // Remember.
        isAnimating = animating
        // Each bar gets its own rhythm.
        for (index, bar) in bars.enumerated() {
            // Moving: install a repeating bounce.
            if animating {
                // Bounce the height.
                let bounce = CAKeyframeAnimation(keyPath: "transform.scale.y")
                // A rhythm per bar, so they don't move in step.
                bounce.values = Self.rhythm(for: index)
                // A slightly different length per bar.
                bounce.duration = 0.9 + Double(index % 3) * 0.17
                // Forever.
                bounce.repeatCount = .infinity
                // There and back.
                bounce.autoreverses = true
                // Smooth.
                bounce.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                // Start part-way through, so bars don't start together.
                bounce.timeOffset = Double(index) * 0.23
                // Install it.
                bar.add(bounce, forKey: "bounce")
            } else {
                // Still: remove the bounce.
                bar.removeAnimation(forKey: "bounce")
            }
        }
    }

    /// Puts every bar back at its resting height at once.
    private func rest() {
        // No implicit animation.
        CATransaction.begin()
        // Turn it off.
        CATransaction.setDisableActions(true)
        // Each bar.
        for bar in bars { bar.transform = CATransform3DMakeScale(1, Self.restingScale, 1) }
        // Apply.
        CATransaction.commit()
    }

    /// Sets each bar to a live height.
    /// - Parameter levels: 0…1 per bar.
    private func showLive(_ levels: [Float]) {
        // The rhythm stops.
        if isAnimating {
            // Each bar.
            for bar in bars { bar.removeAnimation(forKey: "bounce") }
            // Not bouncing now.
            isAnimating = false
        }
        // A short glide between updates.
        CATransaction.begin()
        // About one update long.
        CATransaction.setAnimationDuration(0.06)
        // Even motion.
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        // Each bar.
        for (index, bar) in bars.enumerated() {
            // Its band, or the last one.
            let level = CGFloat(levels.isEmpty ? 0 : levels[min(index, levels.count - 1)])
            // Never below the resting height.
            bar.transform = CATransform3DMakeScale(1, max(Self.restingScale, level), 1)
        }
        // Apply.
        CATransaction.commit()
    }

    /// The heights a bar passes through, as fractions of the full height.
    /// - Parameter index: The bar's position.
    static func rhythm(for index: Int) -> [CGFloat] {
        // Four hand-picked patterns, repeated across bars.
        let patterns: [[CGFloat]] = [
            // Tall, quick.
            [0.35, 1.0, 0.55, 0.85, 0.4],
            // Mid, steady.
            [0.6, 0.3, 0.9, 0.45, 0.75],
            // Low then high.
            [0.3, 0.7, 0.4, 1.0, 0.5],
            // Lively.
            [0.8, 0.45, 0.65, 0.3, 0.95],
        ]
        // Pick by index.
        return patterns[index % patterns.count]
    }
}
