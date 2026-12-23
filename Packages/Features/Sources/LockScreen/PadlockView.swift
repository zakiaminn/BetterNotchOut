// NotchUI provides the island's theme.
import NotchUI
// Observation provides the @Observable macro.
import Observation
// SwiftUI draws the padlock.
import SwiftUI

/// Whether the padlock in the notch is open.
@MainActor
@Observable
final class PadlockModel {
    /// Open or closed.
    var isOpen = false
    /// Whether it moves; off with Reduce Motion.
    var isAnimated = true
}

/// The padlock's hook: two legs and an arch.
struct Shackle: Shape {
    /// The hook in a rectangle.
    /// - Parameter rect: The room it has.
    func path(in rect: CGRect) -> Path {
        // A new path.
        var path = Path()
        // The arch is half a circle as wide as the hook.
        let radius = rect.width / 2
        // From the foot of the left leg.
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        // Up.
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        // Over.
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.minY + radius), radius: radius, startAngle: .degrees(180),
            endAngle: .degrees(0), clockwise: false)
        // Down the right leg.
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        // Done.
        return path
    }
}

/// A small padlock that snaps shut and springs open, drawn here rather than taken from anywhere.
struct PadlockView: View {
    /// Open or closed.
    let model: PadlockModel
    /// How tall it is, in points.
    var height: CGFloat = 15
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// The system's Reduce Motion.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The body with the hook behind it.
    var body: some View {
        // Open or closed.
        let isOpen = model.isOpen
        // Everything is measured in this.
        let unit = height / 15
        // The hook behind the body.
        ZStack(alignment: .bottom) {
            // The hook.
            Shackle()
                // A round line.
                .stroke(theme.primary, style: StrokeStyle(lineWidth: 1.7 * unit, lineCap: .round))
                // Narrower than the body.
                .frame(width: 6.4 * unit, height: 8 * unit)
                // Swings around its right leg when it opens.
                .rotationEffect(.degrees(isOpen ? 24 : 0), anchor: UnitPoint(x: 1, y: 0.95))
                // Into the body when closed, out of it when open.
                .offset(y: (isOpen ? -8.2 : -6.2) * unit)
            // The body.
            RoundedRectangle(cornerRadius: 2.4 * unit, style: .continuous)
                // Filled.
                .fill(theme.primary)
                // Wider than tall.
                .frame(width: 11.5 * unit, height: 8.6 * unit)
                // The keyhole.
                .overlay {
                    // A slot.
                    Capsule()
                        // As dark as the island.
                        .fill(.black.opacity(0.75))
                        // Small, and level with the hook when it's shut.
                        .frame(width: 1.6 * unit, height: 3.4 * unit)
                }
        }
        // The room it takes, with space for the open hook.
        .frame(width: 15 * unit, height: height, alignment: .bottom)
        // A short spring, unless motion is reduced.
        .animation(
            model.isAnimated && !reduceMotion ? .spring(response: 0.32, dampingFraction: 0.55) : nil, value: isOpen
        )
        // Spoken as what it says.
        .accessibilityElement()
        // Its state.
        .accessibilityLabel(
            isOpen
                ? Text("Unlocked", bundle: .module)
                : Text("Locked", bundle: .module))
    }
}

/// The word beside the notch, opposite the padlock.
struct PadlockWord: View {
    /// Open or closed.
    let model: PadlockModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// One word.
    var body: some View {
        // Short enough for the wing.
        Text(model.isOpen ? "Unlocked" : "Locked", bundle: .module)
            // The pill's size.
            .font(theme.font(.pill))
            // One line.
            .lineLimit(1)
            // Smaller rather than cut off.
            .minimumScaleFactor(0.7)
            // Readable.
            .foregroundStyle(theme.primary)
            // The padlock says it already.
            .accessibilityHidden(true)
    }
}
