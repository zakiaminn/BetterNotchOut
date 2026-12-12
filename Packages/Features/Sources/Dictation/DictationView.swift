// NotchUI provides the theme.
import NotchUI
// SwiftUI provides views.
import SwiftUI

/// The microphone beside the notch.
struct DictationIcon: View {
    /// What's going on.
    let model: DictationModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Red while it listens.
    var body: some View {
        // The symbol.
        Image(systemName: model.phase == .listening ? "mic.fill" : "mic")
            // As large as other activities'.
            .font(.system(size: 13 * theme.layoutScale, weight: .semibold))
            // Red means recording.
            .foregroundStyle(model.phase == .listening ? AnyShapeStyle(.red) : AnyShapeStyle(theme.secondary))
            // Spoken.
            .accessibilityLabel(Text("Dictation", bundle: .module))
    }
}

/// How loud the voice is, as five bars.
struct DictationLevel: View {
    /// What's going on.
    let model: DictationModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the user prefers less movement.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How tall each bar gets compared with the middle one.
    private static let shape: [Double] = [0.45, 0.75, 1, 0.75, 0.45]

    /// The bars, or a spinner at the end.
    var body: some View {
        // The last words.
        if model.phase == .finishing {
            // Working.
            ProgressView().controlSize(.mini)
        } else {
            // Side by side.
            HStack(spacing: 2) {
                // Each one.
                ForEach(Self.shape.indices, id: \.self) { index in
                    // Rounded.
                    Capsule()
                        // Like the text.
                        .fill(theme.primary)
                        // Never gone.
                        .frame(width: 2.5, height: 3 + 11 * model.level * Self.shape[index])
                }
            }
            // As tall as the loudest.
            .frame(height: 14)
            // Pieces of sound come ten times a second.
            .animation(reduceMotion ? nil : .linear(duration: 0.1), value: model.level)
            // Just decoration.
            .accessibilityHidden(true)
        }
    }
}

/// The words so far, under the notch.
struct DictationStrip: View {
    /// What's going on.
    let model: DictationModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The latest words that fit.
    var body: some View {
        // The text, or what to do.
        Group {
            // Nothing understood yet.
            if model.text.isEmpty {
                // Go ahead.
                Text("Listening…", bundle: .module)
                    // Quieter than words.
                    .foregroundStyle(theme.secondary)
            } else {
                // The words.
                Text(verbatim: model.text)
                    // Like other text.
                    .foregroundStyle(theme.primary)
            }
        }
        // Small.
        .font(theme.font(.pill))
        // One line.
        .lineLimit(1)
        // The end is what matters.
        .truncationMode(.head)
        // Away from the corners.
        .padding(.horizontal, 14)
        // Centered in the strip.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A little above the edge.
        .padding(.bottom, 3)
    }
}
