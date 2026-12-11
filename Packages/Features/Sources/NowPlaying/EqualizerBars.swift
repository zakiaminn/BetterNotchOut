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

    /// Not used: the view is only made in code.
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

    /// Stops watching the power state.
    isolated deinit {
        // Remove the observer.
        if let powerObserver { NotificationCenter.default.removeObserver(powerObserver) }
    }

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
