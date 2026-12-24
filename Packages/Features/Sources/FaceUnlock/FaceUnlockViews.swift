// NotchUI provides the theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The scan's symbol in the island: a face in a circle whose ring turns while the camera looks. Our own
/// drawing, since Apple's symbol stands for Apple's Face ID.
struct FaceUnlockSymbol: View {
    /// What the scan is doing.
    let model: FaceUnlockModel
    /// Whether movement is unwelcome.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Whether the ring has started to turn.
    @State private var isTurning = false

    /// The color for each phase.
    private var tint: Color {
        // One each.
        switch model.phase {
        // Neutral.
        case .looking: .white
        // Yes.
        case .recognized: .green
        // No.
        case .unsure: .orange
        }
    }

    /// The ring and what's in it.
    var body: some View {
        // Two layers.
        ZStack {
            // The ring, open while it looks.
            Circle().trim(from: 0, to: model.phase == .looking ? 0.7 : 1)
                // Thin.
                .stroke(tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                // Around and around. A scan takes seconds, so this never runs for long.
                .rotationEffect(.degrees(isTurning && model.phase == .looking ? 360 : 0))
                // Evenly.
                .animation(
                    isTurning && model.phase == .looking
                        ? .linear(duration: 1.2).repeatForever(autoreverses: false) : .default, value: isTurning)
            // The face: smiling, thinking or a check.
            FaceShape(mood: model.phase == .unsure ? -0.4 : model.phase == .recognized ? 1 : 0.35)
                // As thin as the ring.
                .stroke(tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                // Inside.
                .padding(4.5)
        }
        // As large as other symbols.
        .frame(width: 19, height: 19)
        // Changes gently.
        .animation(.smooth(duration: 0.25), value: model.phase)
        // Not when movement is unwelcome.
        .onAppear { isTurning = !reduceMotion }
        // The word says it.
        .accessibilityHidden(true)
    }
}

/// Two eyes and a mouth that smiles or frowns.
struct FaceShape: Shape {
    /// From -1 (frown) to 1 (smile).
    var mood: Double

    /// Lets the mouth move.
    var animatableData: Double {
        // The mood.
        get { mood }
        // Between two of them.
        set { mood = newValue }
    }

    /// The lines.
    func path(in rect: CGRect) -> Path {
        // Drawn.
        Path { path in
            // Both eyes, as short lines.
            for x in [0.22, 0.78] {
                // From here.
                path.move(to: CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * 0.14))
                // To there.
                path.addLine(to: CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * 0.34))
            }
            // The corners of the mouth.
            let y = rect.minY + rect.height * 0.74
            // The left one.
            path.move(to: CGPoint(x: rect.minX + rect.width * 0.16, y: y))
            // Down for a smile, up for a frown.
            path.addQuadCurve(
                to: CGPoint(x: rect.minX + rect.width * 0.84, y: y),
                control: CGPoint(x: rect.midX, y: y + rect.height * 0.42 * mood))
        }
    }
}

/// The scan's word in the island.
struct FaceUnlockWord: View {
    /// What the scan is doing.
    let model: FaceUnlockModel

    /// One or two words.
    var body: some View {
        // Each phase.
        Group {
            // One each.
            switch model.phase {
            // The camera is on.
            case .looking: Text("Looking…", bundle: .module)
            // It's the user.
            case .recognized: Text("Hello", bundle: .module)
            // It isn't, or not surely.
            case .unsure: Text("Not sure", bundle: .module)
            }
        }
        // As the padlock's word.
        .font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.white)
        // Changes gently.
        .contentTransition(.opacity).animation(.smooth(duration: 0.25), value: model.phase)
    }
}

/// Lights up a face in the dark: a wide bright frame along the edges of the screen, with the middle clear.
struct FaceLightView: View {
    /// The frame.
    var body: some View {
        // In proportion to the screen.
        GeometryReader { proxy in
            // How wide.
            let width = min(proxy.size.width, proxy.size.height) * 0.16
            // Bright at the edge, soft towards the middle.
            Rectangle().strokeBorder(Color(red: 1, green: 0.97, blue: 0.92), lineWidth: width)
                // Soft.
                .blur(radius: width * 0.3)
        }
        // Up to the very edge.
        .ignoresSafeArea()
        // Only light.
        .accessibilityHidden(true)
    }
}
