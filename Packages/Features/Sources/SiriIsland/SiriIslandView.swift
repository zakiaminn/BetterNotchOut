// AppKit knows which symbols this macOS has.
import AppKit
// NotchUI provides the theme.
import NotchUI
// SwiftUI provides views.
import SwiftUI

/// The symbol that stands for Siri.
enum SiriSymbol {
    /// Siri's own, or a wave where macOS doesn't have it.
    static let name =
        NSImage(systemSymbolName: "siri", accessibilityDescription: nil) == nil ? "waveform.circle.fill" : "siri"
    /// Siri's colors.
    static let colors = LinearGradient(
        colors: [.cyan, .blue, .purple, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// Siri's mark beside the notch.
struct SiriMark: View {
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The symbol in Siri's colors.
    var body: some View {
        // The symbol.
        Image(systemName: SiriSymbol.name)
            // As large as other activities'.
            .font(.system(size: 14 * theme.layoutScale, weight: .semibold))
            // Colorful.
            .foregroundStyle(SiriSymbol.colors)
            // Spoken.
            .accessibilityLabel(Text("Siri is on screen", bundle: .module))
    }
}

/// A moving wave on the other side.
struct SiriWave: View {
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the user prefers less movement.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The wave in Siri's colors.
    var body: some View {
        // The symbol.
        Image(systemName: "waveform")
            // As large as the mark.
            .font(.system(size: 13 * theme.layoutScale, weight: .semibold))
            // Colorful.
            .foregroundStyle(SiriSymbol.colors)
            // Moves while Siri is there.
            .symbolEffect(.variableColor.iterative, isActive: !reduceMotion)
            // Just decoration.
            .accessibilityHidden(true)
    }
}
