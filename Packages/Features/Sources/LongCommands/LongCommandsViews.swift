// NotchKit shortens paths and provides the settings page.
import NotchKit
// NotchUI provides the island's look.
import NotchUI
// SwiftUI draws.
import SwiftUI

/// The icon beside the notch.
struct CommandIcon: View {
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// A prompt.
    var body: some View {
        // In the island's color.
        Image(systemName: "chevron.right.square").font(theme.font(.pill)).foregroundStyle(theme.accent)
    }
}

/// How long a command has been running.
struct CommandClock: View {
    /// When it began.
    let started: Date
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Minutes and seconds.
    var body: some View {
        // The system counts, once a second and only while it's on screen.
        Text(timerInterval: started...Date.distantFuture, countsDown: false)
            .font(theme.font(.pill)).monospacedDigit().foregroundStyle(theme.primary)
            .multilineTextAlignment(.trailing).lineLimit(1)
    }
}

/// The command under the pointer.
struct CommandDetails: View {
    /// The command.
    let command: RunningCommand
    /// How many more run.
    let others: Int
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The command over its folder.
    var body: some View {
        // Close together.
        VStack(alignment: .leading, spacing: 3) {
            // What.
            Text(verbatim: command.title).font(.system(size: 12 * theme.layoutScale, design: .monospaced)).lineLimit(1)
                .foregroundStyle(theme.primary)
            // Where, and what else.
            HStack {
                // The folder.
                Text(verbatim: UserHome.abbreviated(command.folder)).lineLimit(1).truncationMode(.head)
                // Apart.
                Spacer(minLength: 0)
                // The others.
                if others > 0 { Text("and \(others) more", bundle: .module) }
            }
            .font(theme.font(.caption)).foregroundStyle(theme.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 18)
    }
}

/// The Long Commands page in Settings.
extension LongCommandsFeature {
    /// The page: the switch, the threshold and what's left out.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The settings.
        let settings = context.settings
        // What's shown.
        let shown = String(localized: "What's shown", bundle: .module)
        // How it works.
        let how = String(localized: "How it works", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "chevron.right.square",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch first.
                context.enabledRow(),
                // How long is long.
                SettingsRow(
                    id: "threshold", title: String(localized: "Show commands after", bundle: .module), section: shown,
                    keywords: ["seconds", "time", "duration", "threshold"]
                ) {
                    // A slider.
                    NumberSliderRow(
                        settings: settings, key: LongCommandsSettings.threshold,
                        title: String(localized: "Show commands after", bundle: .module),
                        range: LongCommandsSettings.thresholds, step: 5
                    ) { value in
                        // In seconds.
                        String(localized: "\(Int(value)) s", bundle: .module)
                    }
                },
                // Not twice.
                SettingsRow(
                    id: "quietInFront",
                    title: String(localized: "No result while its terminal is in front", bundle: .module),
                    section: shown, keywords: ["popup", "quiet", "terminal"]
                ) {
                    // Its switch.
                    SettingToggleRow(
                        settings: settings, key: LongCommandsSettings.quietInFront,
                        title: String(localized: "No result while its terminal is in front", bundle: .module),
                        detail: String(localized: "The clock is always shown.", bundle: .module))
                },
                // What's left out.
                SettingsRow(
                    id: "ignored", title: String(localized: "Never show", bundle: .module), section: shown,
                    keywords: ["ignore", "exclude", "vim", "ssh", "programs"]
                ) {
                    // A field.
                    IgnoredRow(settings: settings)
                },
                // How it works.
                SettingsRow(
                    id: "how", title: how, section: how,
                    keywords: ["zshrc", "zsh", "shell", "hook", "privacy", "terminal"]
                ) {
                    // In words, with what went wrong.
                    HowRow(status: .shared)
                },
            ])
    }
}

/// The programs the user doesn't want to see.
private struct IgnoredRow: View {
    /// The settings.
    let settings: SettingsStore

    /// A field with an example.
    var body: some View {
        // One line.
        TextField(
            text: settings.binding(LongCommandsSettings.ignored), prompt: Text(verbatim: "npm, tail")
        ) {
            // Its name.
            Text("Never show", bundle: .module)
            // What's left out anyway.
            Text(
                "Programs you use until you leave them, such as vim, ssh or claude, are left out already, and so is any command with a space in front.",
                bundle: .module)
        }
    }
}

/// How it works, and what went wrong.
private struct HowRow: View {
    /// The state.
    let status: LongCommandsStatus

    /// The words.
    var body: some View {
        // One below the other.
        VStack(alignment: .leading, spacing: 6) {
            // In words.
            Text(
                "Four lines at the end of ~/.zshrc tell the app when a command begins and ends. Terminal windows that are open already need a new shell first. Commands are only shown: they aren't stored, logged or sent anywhere. Turning this off takes the lines out again.",
                bundle: .module
            )
            .foregroundStyle(.secondary)
            // What went wrong.
            if let problem = status.problem { Text(problem).foregroundStyle(.orange) }
        }
        .font(.callout).fixedSize(horizontal: false, vertical: true)
    }
}
