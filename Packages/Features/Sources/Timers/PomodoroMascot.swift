// SwiftUI provides shapes and views.
import SwiftUI

/// The mood the mascot shows.
enum MascotMood: Equatable, Sendable {
    /// Waiting to start: wide awake.
    case ready
    /// Focusing: narrowed eyes, a sprout that grows with the session.
    case focusing
    /// On a break: eyes closed, smiling.
    case resting
    /// A phase just ended: surprised.
    case alert
}

/// The Pomodoro mascot (TIME-03): a round seed with a sprout on top that grows as a focus session
/// goes on. Original art drawn from simple shapes; nothing is borrowed.
struct PomodoroMascot: View {
    /// What it feels.
    let mood: MascotMood
    /// How far the current phase has gone, 0 to 1 (grows the sprout while focusing).
    let progress: Double
    /// The body's color.
    let color: Color
    /// Its height in points.
    var size: CGFloat = 44

    /// Body, face and sprout.
    var body: some View {
        // Drawn in a square of the given size.
        ZStack {
            // The sprout behind the head, so its stem tucks under the body.
            Sprout(growth: mood == .focusing ? max(0.15, progress) : (mood == .resting ? 1 : 0.15))
                // Leaf green.
                .fill(Color(red: 0.42, green: 0.78, blue: 0.43))
                // Sits on top of the body.
                .frame(width: size * 0.5, height: size * 0.42)
                // Moved up above the head.
                .offset(y: -size * 0.36)
            // The body: a slightly squashed circle.
            Ellipse()
                // The phase color.
                .fill(color.gradient)
                // Wider than tall.
                .frame(width: size * 0.86, height: size * 0.74)
                // Lowered a little to leave room for the sprout.
                .offset(y: size * 0.08)
            // The face.
            MascotFace(mood: mood)
                // Dark features.
                .stroke(
                    Color.black.opacity(0.78), style: StrokeStyle(lineWidth: max(1.2, size * 0.045), lineCap: .round)
                )
                // The face's area.
                .frame(width: size * 0.5, height: size * 0.3)
                // On the body.
                .offset(y: size * 0.1)
        }
        // A square frame.
        .frame(width: size, height: size)
        // Purely decorative.
        .accessibilityHidden(true)
    }
}

/// Two leaves on a stem; `growth` from 0 (a nub) to 1 (full leaves).
struct Sprout: Shape {
    /// How grown the sprout is.
    var growth: Double

    /// Animates growth changes smoothly.
    var animatableData: Double {
        // Read the growth.
        get { growth }
        // Write the growth.
        set { growth = newValue }
    }

    /// The stem and two leaves.
    /// - Parameter rect: The area to draw in.
    func path(in rect: CGRect) -> Path {
        // Clamp the growth.
        let grown = min(1, max(0, growth))
        // The drawing.
        var path = Path()
        // Bottom center, where the stem meets the head.
        let base = CGPoint(x: rect.midX, y: rect.maxY)
        // The stem's top, higher as it grows.
        let top = CGPoint(x: rect.midX, y: rect.maxY - rect.height * (0.3 + 0.45 * grown))
        // The stem's width.
        let stem = max(1, rect.width * 0.08)
        // A rounded stem.
        path.addRoundedRect(
            in: CGRect(x: base.x - stem / 2, y: top.y, width: stem, height: base.y - top.y),
            cornerSize: CGSize(width: stem / 2, height: stem / 2))
        // Leaf size grows with the sprout.
        let leaf = CGSize(width: rect.width * 0.46 * grown, height: rect.height * 0.3 * grown)
        // No leaves on a nub.
        guard leaf.width > 0.5 else { return path }
        // The left leaf, tilted up.
        path.addPath(
            Ellipse().path(in: CGRect(x: -leaf.width, y: -leaf.height / 2, width: leaf.width, height: leaf.height))
                .applying(CGAffineTransform(rotationAngle: .pi / 7).concatenating(.init(translationX: top.x, y: top.y)))
        )
        // The right leaf, mirrored.
        path.addPath(
            Ellipse().path(in: CGRect(x: 0, y: -leaf.height / 2, width: leaf.width, height: leaf.height))
                .applying(
                    CGAffineTransform(rotationAngle: -.pi / 7).concatenating(.init(translationX: top.x, y: top.y))))
        // The finished sprout.
        return path
    }
}

/// The mascot's eyes and mouth as strokes.
struct MascotFace: Shape {
    /// What it feels.
    let mood: MascotMood

    /// Eyes and mouth for the mood.
    /// - Parameter rect: The face's area.
    func path(in rect: CGRect) -> Path {
        // The drawing.
        var path = Path()
        // Eye centers, a third in from each side, upper half.
        let eyes = [
            CGPoint(x: rect.minX + rect.width * 0.22, y: rect.minY + rect.height * 0.3),
            CGPoint(x: rect.maxX - rect.width * 0.22, y: rect.minY + rect.height * 0.3),
        ]
        // Eye size.
        let eye = rect.width * 0.1
        // Eyes by mood.
        for center in eyes {
            // Each mood draws its own eyes.
            switch mood {
            case .ready, .alert:
                // Round open eyes (a tiny circle drawn as a stroke reads as a dot).
                let radius = mood == .alert ? eye * 0.9 : eye * 0.5
                // A small circle.
                path.addEllipse(
                    in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            case .focusing:
                // Determined: flat lines.
                path.move(to: CGPoint(x: center.x - eye, y: center.y))
                // Across.
                path.addLine(to: CGPoint(x: center.x + eye, y: center.y))
            case .resting:
                // Closed and happy: little arches.
                path.addArc(
                    center: CGPoint(x: center.x, y: center.y + eye * 0.5), radius: eye, startAngle: .degrees(200),
                    endAngle: .degrees(340), clockwise: false)
            }
        }
        // The mouth, lower center.
        let mouth = CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.78)
        // Mouth by mood.
        switch mood {
        case .ready, .resting:
            // A smile.
            path.addArc(
                center: CGPoint(x: mouth.x, y: mouth.y - eye), radius: eye * 1.3, startAngle: .degrees(30),
                endAngle: .degrees(150), clockwise: false)
        case .focusing:
            // A short straight line.
            path.move(to: CGPoint(x: mouth.x - eye * 0.8, y: mouth.y))
            // Across.
            path.addLine(to: CGPoint(x: mouth.x + eye * 0.8, y: mouth.y))
        case .alert:
            // An "o".
            path.addEllipse(
                in: CGRect(x: mouth.x - eye * 0.6, y: mouth.y - eye * 0.7, width: eye * 1.2, height: eye * 1.2))
        }
        // The finished face.
        return path
    }
}
