import SwiftUI

/// A row of keycaps, newest on the right.
struct KeycapRow: View {
    /// The caps.
    let model: KeystrokesModel
    /// The text size.
    let fontSize: CGFloat

    /// The row.
    var body: some View {
        // Left to right.
        HStack(spacing: fontSize * 0.3) {
            // Each cap.
            ForEach(model.strokes) { stroke in
                // One cap.
                Keycap(stroke: stroke, fontSize: fontSize)
                    // Fades and grows in.
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
        }
        // Smooth changes.
        .animation(.spring(duration: 0.25), value: model.strokes)
        // Centered in the window.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One keycap.
struct Keycap: View {
    /// What it shows.
    let stroke: ShownStroke
    /// The text size.
    let fontSize: CGFloat

    /// The cap.
    var body: some View {
        // The label and its count.
        HStack(spacing: fontSize * 0.25) {
            // The keys.
            Text(verbatim: stroke.label)
                // Rounded and bold.
                .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                // One line.
                .lineLimit(1)
            // Repeats.
            if stroke.count > 1 {
                // "×3".
                Text(verbatim: "×\(stroke.count)")
                    // Smaller.
                    .font(.system(size: fontSize * 0.6, weight: .medium, design: .rounded))
                    // Dimmer.
                    .opacity(0.7)
            }
        }
        // White on dark.
        .foregroundStyle(.white)
        // Room around the text.
        .padding(.horizontal, fontSize * 0.5)
        // Room above and below.
        .padding(.vertical, fontSize * 0.25)
        // The cap.
        .background(
            RoundedRectangle(cornerRadius: fontSize * 0.35, style: .continuous)
                // Dark and slightly see-through.
                .fill(Color.black.opacity(0.75))
                // A faint edge.
                .overlay(
                    RoundedRectangle(cornerRadius: fontSize * 0.35, style: .continuous).strokeBorder(
                        .white.opacity(0.18), lineWidth: 1)
                )
        )
        // Lifted off the page.
        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
    }
}
