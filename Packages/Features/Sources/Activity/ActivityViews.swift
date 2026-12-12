// AppKit provides the orb's panel.
import AppKit
// NotchUI provides the island theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The three ring colors: Move, Type and Focus.
enum RingColors {
    /// Move (pointer travel).
    static let move = Color(red: 1.0, green: 0.42, blue: 0.21)
    /// Type (keys).
    static let type = Color(red: 0.2, green: 0.83, blue: 0.68)
    /// Focus (Pomodoro minutes).
    static let focus = Color(red: 0.58, green: 0.47, blue: 1.0)
}

/// One ring: a faint track and an arc for how full it is.
struct ActivityRing: View {
    /// How full, 0 to past 1 (drawn full past 1).
    let progress: Double
    /// Its color.
    let color: Color
    /// The stroke width.
    let width: CGFloat

    /// Track under arc.
    var body: some View {
        // Layered.
        ZStack {
            // The faint track.
            Circle().stroke(color.opacity(0.2), lineWidth: width)
            // The arc, from the top, clockwise.
            Circle()
                // Up to full.
                .trim(from: 0, to: min(1, max(0, progress)))
                // Round ends.
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                // Start at twelve o'clock.
                .rotationEffect(.degrees(-90))
        }
        // Inset by half the stroke so the outer edge stays inside the frame.
        .padding(width / 2)
    }
}

/// Move, Type and Focus rings, nested.
struct ActivityRings: View {
    /// How full each ring is.
    let rings: (move: Double, type: Double, focus: Double)
    /// The overall size.
    let size: CGFloat

    /// Three nested rings.
    var body: some View {
        // The stroke width scales with the size.
        let width = size * 0.11
        // Nested.
        ZStack {
            // Outer: Move.
            ActivityRing(progress: rings.move, color: RingColors.move, width: width)
            // Middle: Type.
            ActivityRing(progress: rings.type, color: RingColors.type, width: width)
                // Inside the outer one.
                .padding(width * 1.15)
            // Inner: Focus.
            ActivityRing(progress: rings.focus, color: RingColors.focus, width: width)
                // Inside the middle one.
                .padding(width * 2.3)
        }
        // Square.
        .frame(width: size, height: size)
        // VoiceOver reads the percentages.
        .accessibilityElement()
        // The summary.
        .accessibilityLabel(
            Text(
                "Move \(Int(rings.move * 100)) percent, Type \(Int(rings.type * 100)) percent, Focus \(Int(rings.focus * 100)) percent",
                bundle: .module))
    }
}

/// The Activity tab: rings, today's numbers and the level.
struct ActivityTabView: View {
    /// The model.
    let model: ActivityModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Rings beside the numbers.
    var body: some View {
        // Today's activity.
        let today = model.today
        // Side by side.
        HStack(spacing: 16) {
            // The rings.
            ActivityRings(rings: model.goals.rings(for: today), size: 96)
            // The numbers.
            VStack(alignment: .leading, spacing: 5) {
                // Move.
                row(
                    RingColors.move, String(localized: "Move", bundle: .module),
                    Self.meters(today.meters) + " / " + Self.meters(model.goals.meters))
                // Type.
                row(
                    RingColors.type, String(localized: "Type", bundle: .module),
                    "\(today.keystrokes.formatted()) / \(model.goals.keystrokes.formatted())")
                // Focus.
                row(
                    RingColors.focus, String(localized: "Focus", bundle: .module),
                    String(
                        localized: "\(Int(today.focusMinutes)) / \(model.goals.focusMinutes) min", bundle: .module))
                // Clicks and the energy estimate.
                Text(
                    "\(today.clicks.formatted()) clicks · about \(Int(today.calories.rounded())) kcal",
                    bundle: .module
                )
                // Small and dim.
                .font(theme.font(.caption)).foregroundStyle(theme.secondary)
                // The level and its progress.
                HStack(spacing: 8) {
                    // The level.
                    Text("Level \(model.level)", bundle: .module).font(theme.font(.caption).weight(.semibold))
                    // Progress to the next.
                    ProgressView(value: model.levelProgress)
                        // Thin.
                        .progressViewStyle(.linear)
                        // Accent.
                        .tint(theme.accent)
                        // Not too wide.
                        .frame(width: 90)
                }
            }
        }
        // The island's text color.
        .foregroundStyle(theme.primary)
        // Padding.
        .padding(.horizontal, 12)
        // Drain the counts every two seconds, only while the tab is on screen.
        .task {
            // Until the tab goes away.
            while !Task.isCancelled {
                // Pull in the latest.
                model.refresh()
                // Wait a little.
                try? await Task.sleep(for: .seconds(2), tolerance: .milliseconds(500))
            }
        }
    }

    /// One labeled row with a color dot.
    /// - Parameters:
    ///   - color: The ring's color.
    ///   - title: The ring's name.
    ///   - value: Today's value against the goal.
    private func row(_ color: Color, _ title: String, _ value: String) -> some View {
        // Dot, name, value.
        HStack(spacing: 6) {
            // The ring's color.
            Circle().fill(color).frame(width: 7, height: 7)
            // The name.
            Text(title).font(theme.font(.caption).weight(.semibold))
            // The value.
            Text(value).font(theme.font(.caption)).monospacedDigit().foregroundStyle(theme.secondary)
        }
    }

    /// A distance in meters, or kilometers past 1000 m.
    /// - Parameter meters: The distance.
    static func meters(_ meters: Double) -> String {
        // Meters with no decimals, or kilometers with one, in the user's units.
        Measurement(value: meters, unit: UnitLength.meters)
            // Natural scale and the user's locale.
            .formatted(
                .measurement(
                    width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0...1))))
    }
}

/// A small floating orb with the rings and the level, draggable anywhere.
@MainActor
final class ActivityOrb {
    /// The panel.
    let panel: NSPanel

    /// Builds the orb (not shown yet).
    /// - Parameter model: The model.
    init(model: ActivityModel) {
        // A small borderless panel that never takes focus.
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 76, height: 76), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        // Above normal windows.
        panel.level = .floating
        // On every Space.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // Clear around the circle.
        panel.backgroundColor = .clear
        // Not opaque.
        panel.isOpaque = false
        // A soft shadow.
        panel.hasShadow = true
        // Drag it by its body.
        panel.isMovableByWindowBackground = true
        // Kept while hidden.
        panel.isReleasedWhenClosed = false
        // The rings.
        panel.contentView = NSHostingView(rootView: ActivityOrbView(model: model))
    }

    /// Shows the orb near the top right of the main screen.
    func show() {
        // The usable area of the main screen.
        if let frame = NSScreen.main?.visibleFrame {
            // Near the top right corner.
            panel.setFrameOrigin(NSPoint(x: frame.maxX - 100, y: frame.maxY - 100))
        }
        // Show without activating the app.
        panel.orderFrontRegardless()
    }
}

/// The orb's content: rings on a dark disc with the level in the middle.
struct ActivityOrbView: View {
    /// The model.
    let model: ActivityModel

    /// Disc, rings and level.
    var body: some View {
        // Layered.
        ZStack {
            // A dark disc.
            Circle().fill(Color.black.opacity(0.82))
            // The rings.
            ActivityRings(rings: model.goals.rings(for: model.today), size: 62)
            // The level.
            Text("\(model.level)").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(.white)
        }
        // The panel's size.
        .frame(width: 76, height: 76)
        // Drain the counts every five seconds while it's shown.
        .task {
            // Until it goes away.
            while !Task.isCancelled {
                // Pull in the latest.
                model.refresh()
                // Wait.
                try? await Task.sleep(for: .seconds(5), tolerance: .seconds(1))
            }
        }
    }
}
