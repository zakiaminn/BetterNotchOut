import NotchKit
import SwiftUI
import SystemBridge

/// The Record tab: start buttons and options, or the running recording with Stop.
struct ScreenRecorderView: View {
    /// What to show.
    let model: ScreenRecorderModel
    /// The settings, for the option switches.
    let settings: SettingsStore
    /// Starts (or stops) a recording.
    let onRecord: @MainActor (CapturePickerMode) -> Void
    /// Stops the recording.
    let onStop: @MainActor () -> Void
    /// Shows a file in Finder.
    let onReveal: @MainActor (URL) -> Void
    /// Opens a file.
    let onOpen: @MainActor (URL) -> Void
    /// Asks for Screen Recording.
    let onAllow: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The tab.
    var body: some View {
        // Top to bottom.
        VStack(alignment: .leading, spacing: 8) {
            // Running.
            if model.isRecording {
                // The time and Stop.
                HStack {
                    // A red dot.
                    Image(systemName: "record.circle.fill").foregroundStyle(.red)
                    // The time so far.
                    RecordingClock(model: model)
                    // Push Stop right.
                    Spacer()
                    // Saves the recording.
                    Button(String(localized: "Stop", bundle: .module), action: onStop)
                        // Not while finishing.
                        .disabled(model.isBusy)
                }
            } else {
                // The two ways to start.
                HStack(spacing: 8) {
                    // An area (Space picks a window).
                    startButton(
                        .area, title: String(localized: "Record Area", bundle: .module),
                        symbol: "rectangle.dashed.badge.record")
                    // A whole display.
                    startButton(.screen, title: String(localized: "Record Screen", bundle: .module), symbol: "display")
                }
                // The options.
                HStack(spacing: 12) {
                    // What the Mac plays.
                    option(String(localized: "Sound", bundle: .module), key: ScreenRecorderSettings.systemAudio)
                    // The microphone, when this Mac can.
                    if ScreenRecordingOptions.supportsMicrophoneAndClicks {
                        // The switch.
                        option(String(localized: "Mic", bundle: .module), key: ScreenRecorderSettings.microphone)
                        // Clicks.
                        option(String(localized: "Clicks", bundle: .module), key: ScreenRecorderSettings.showClicks)
                    }
                    // The pointer.
                    option(String(localized: "Pointer", bundle: .module), key: ScreenRecorderSettings.showCursor)
                }
            }
            // Screen Recording missing.
            if !model.allowed {
                // A note and a button.
                HStack {
                    // Why nothing works.
                    Text("Screen Recording is off for BetterNotchOut.", bundle: .module)
                        // Small and dim.
                        .font(theme.font(.caption)).foregroundStyle(theme.secondary)
                    // Push the button right.
                    Spacer()
                    // Ask.
                    Button(String(localized: "Allow", bundle: .module), action: onAllow)
                }
            } else if let problem = model.problem {
                // The last problem.
                Text(problem).font(theme.font(.caption)).foregroundStyle(theme.secondary).lineLimit(2)
            }
            // The last recording.
            if let file = model.lastFile, !model.isRecording {
                // Its name and buttons.
                HStack {
                    // The name.
                    Text(file.lastPathComponent).font(theme.font(.caption)).lineLimit(1).truncationMode(.middle)
                    // Push the buttons right.
                    Spacer()
                    // Play it.
                    Button(String(localized: "Open", bundle: .module)) { onOpen(file) }
                    // Find it.
                    Button(String(localized: "Show in Finder", bundle: .module)) { onReveal(file) }
                }
            }
        }
        // The island's text style.
        .font(theme.font(.body))
        // The island's text color.
        .foregroundStyle(theme.primary)
        // Inset from the island's edges.
        .padding(.horizontal, 12)
    }

    /// A start button.
    /// - Parameters:
    ///   - mode: Area or screen.
    ///   - title: Its label.
    ///   - symbol: Its icon.
    private func startButton(_ mode: CapturePickerMode, title: String, symbol: String) -> some View {
        // Starts it.
        Button {
            // Go.
            onRecord(mode)
        } label: {
            // Icon and label.
            Label(title, systemImage: symbol)
                // Equal widths.
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                // The whole tile is clickable.
                .contentShape(Rectangle())
                // A faint tile.
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.primary.opacity(0.08)))
        }
        // No system chrome.
        .buttonStyle(.plain)
        // Not while starting.
        .disabled(model.isBusy)
    }

    /// A small switch bound to a setting.
    /// - Parameters:
    ///   - title: Its label.
    ///   - key: The setting.
    private func option(_ title: String, key: SettingKey<Bool>) -> some View {
        // A checkbox-style switch.
        Toggle(title, isOn: Binding(get: { settings.value(key) }, set: { settings.set($0, for: key) }))
            // Compact.
            .toggleStyle(.checkbox)
            // Small text.
            .font(theme.font(.caption))
    }
}
