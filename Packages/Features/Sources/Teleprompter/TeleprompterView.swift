import NotchKit
import SwiftUI

/// The Prompter tab: controls, the speed and the script editor.
struct TeleprompterView: View {
    /// What to show.
    @Bindable var model: TeleprompterModel
    /// The scrolling.
    let engine: TeleprompterEngine
    /// The settings, for the speed.
    let settings: SettingsStore
    /// Shows or hides the strip.
    let onToggle: @MainActor () -> Void
    /// Plays or pauses.
    let onPlayPause: @MainActor () -> Void
    /// Back to the top.
    let onRestart: @MainActor () -> Void
    /// Turns voice following on or off.
    let onFollow: @MainActor (Bool) -> Void
    /// Applies a preset.
    let onPreset: @MainActor (TeleprompterPreset) -> Void
    /// Loads a script file.
    let onOpen: @MainActor () -> Void
    /// The script was edited.
    let onEdit: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The tab.
    var body: some View {
        // Top to bottom.
        VStack(alignment: .leading, spacing: 8) {
            // The controls.
            HStack(spacing: 10) {
                // Show or hide.
                Button(
                    model.isShowing
                        ? String(localized: "Hide", bundle: .module) : String(localized: "Show", bundle: .module),
                    action: onToggle)
                // Play or pause.
                Button(action: onPlayPause) { Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill") }
                    // The voice drives it instead.
                    .disabled(model.isFollowing)
                // Top.
                Button(action: onRestart) { Image(systemName: "backward.end.fill") }
                // Follow the voice.
                Toggle(
                    String(localized: "Follow my voice", bundle: .module),
                    isOn: Binding(get: { settings.value(TeleprompterSettings.followVoice) }, set: { onFollow($0) })
                )
                // A checkbox.
                .toggleStyle(.checkbox)
                // Push the rest right.
                Spacer()
                // Presets.
                Menu(String(localized: "Presets", bundle: .module)) {
                    // Each one.
                    ForEach(TeleprompterPreset.allCases, id: \.self) { preset in
                        // Applies it.
                        Button(preset.label) { onPreset(preset) }
                    }
                }
                // Compact.
                .fixedSize()
                // Load a file.
                Button(String(localized: "Open…", bundle: .module), action: onOpen)
            }
            // The speed.
            HStack {
                // Slow.
                Image(systemName: "tortoise").foregroundStyle(theme.secondary)
                // The slider.
                Slider(
                    value: Binding(
                        get: { settings.value(TeleprompterSettings.speed) },
                        set: { settings.set($0.rounded(), for: TeleprompterSettings.speed) }),
                    in: TeleprompterSettings.speedRange)
                // Fast.
                Image(systemName: "hare").foregroundStyle(theme.secondary)
            }
            // Not while following.
            .disabled(model.isFollowing)
            // The script.
            TextEditor(text: $model.scriptText)
                // Small and readable.
                .font(.system(size: 12))
                // No system background.
                .scrollContentBackground(.hidden)
                // A faint well.
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.primary.opacity(0.06)))
                // Edits applied.
                .onChange(of: model.scriptText) { onEdit() }
            // A problem.
            if let problem = model.problem {
                // Said.
                Text(problem).font(theme.font(.caption)).foregroundStyle(theme.secondary).lineLimit(2)
            }
        }
        // The island's text style.
        .font(theme.font(.body))
        // The island's text color.
        .foregroundStyle(theme.primary)
        // Inset from the island's edges.
        .padding(.horizontal, 12)
    }
}
