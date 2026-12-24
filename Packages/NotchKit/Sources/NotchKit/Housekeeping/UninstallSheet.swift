// SwiftUI provides the view types.
import SwiftUI

/// Says what will be removed, asks what isn't obvious, and shows how it's going (APP-06).
struct UninstallSheet: View {
    /// Uninstalls.
    let housekeeper: Housekeeper
    /// Closes the sheet.
    @Environment(\.dismiss) private var dismiss
    /// What the user chose.
    @State private var choices = Housekeeper.Choices()
    /// Whether it's done and the app is about to end.
    @State private var isDone = false

    /// Whether it was tried at least once.
    private var hasBegun: Bool {
        // Something has a state.
        !housekeeper.progress.isEmpty
    }

    /// The title, the parts, the choices and the buttons.
    var body: some View {
        // From top to bottom.
        VStack(alignment: .leading, spacing: 16) {
            // The title.
            Text(
                isDone
                    ? String(localized: "BetterNotchOut is uninstalled", bundle: .module)
                    : String(localized: "Uninstall BetterNotchOut?", bundle: .module)
            )
            // Like an alert's.
            .font(.headline)
            // What stays.
            Text(
                "Screenshots, recordings and notes you saved yourself stay where they are. This can't be undone.",
                bundle: .module
            )
            // Dimmed.
            .foregroundStyle(.secondary)
            // All of it, on several lines.
            .fixedSize(horizontal: false, vertical: true)
            // The parts.
            VStack(alignment: .leading, spacing: 8) {
                // In the order they happen.
                ForEach(Housekeeper.Step.allCases, id: \.self) { step in
                    // One line, or more if something's wrong.
                    UninstallStepRow(step: step, progress: housekeeper.progress[step])
                }
            }
            // Before it begins.
            if !isDone {
                // Separates the choices.
                Divider()
                // The app.
                Toggle(isOn: $choices.trashesApp) { Text("Move the app to the Trash", bundle: .module) }
                    // Not while it's going on.
                    .disabled(housekeeper.isWorking)
                // iCloud Drive, if there's something in it.
                if let cloud = housekeeper.places.cloudFolder, FileManager.default.fileExists(atPath: cloud.path) {
                    // For every Mac, so it's off.
                    Toggle(isOn: $choices.clearsCloud) {
                        // The label.
                        Text("Delete what it saved in iCloud Drive", bundle: .module)
                        // Why it's off.
                        Text("Your other Macs use that folder too.", bundle: .module)
                    }
                    // Not while it's going on.
                    .disabled(housekeeper.isWorking)
                }
            }
            // The buttons.
            buttons
        }
        // Like other sheets.
        .padding(20)
        // Wide enough for the explanations.
        .frame(width: 460)
        // Checkboxes, because these aren't settings.
        .toggleStyle(.checkbox)
        // Not by accident in the middle of it.
        .interactiveDismissDisabled(housekeeper.isWorking || isDone)
    }

    /// The buttons for the state it's in.
    private var buttons: some View {
        // On the right.
        HStack {
            // Pushes them there.
            Spacer()
            // Over.
            if isDone {
                // The only thing left.
                Button {
                    housekeeper.leave()
                } label: {
                    Text("Quit", bundle: .module)
                }
                // Return does it.
                .keyboardShortcut(.defaultAction)
            } else {
                // Not after all.
                Button {
                    dismiss()
                } label: {
                    Text("Cancel", bundle: .module)
                }
                // Esc does it.
                .keyboardShortcut(.cancelAction)
                // Too late in the middle of it.
                .disabled(housekeeper.isWorking)
                // Another program's file is in the way.
                if case .failed = housekeeper.progress[.changes] {
                    // The user has read why.
                    Button(role: .destructive) {
                        uninstall(ignoringProblems: true)
                    } label: {
                        // The rest goes.
                        Text("Uninstall Anyway", bundle: .module)
                    }
                    // Once.
                    .disabled(housekeeper.isWorking)
                }
                // Go.
                Button(role: .destructive) {
                    uninstall(ignoringProblems: false)
                } label: {
                    // The first time or again.
                    Text(
                        hasBegun && !housekeeper.isWorking
                            ? String(localized: "Try Again", bundle: .module)
                            : String(localized: "Uninstall", bundle: .module))
                }
                // Once.
                .disabled(housekeeper.isWorking)
            }
        }
    }

    /// Uninstalls with the user's choices.
    /// - Parameter ignoringProblems: Whether to go on without another program's file.
    private func uninstall(ignoringProblems: Bool) {
        // Theirs.
        choices.ignoresProblems = ignoringProblems
        // The view follows along.
        Task { isDone = await housekeeper.uninstall(choices) }
    }
}

/// One part of uninstalling, with a mark for how it went.
private struct UninstallStepRow: View {
    /// The part.
    let step: Housekeeper.Step
    /// How it went; nil before it began.
    let progress: Housekeeper.Progress?

    /// The mark and the words.
    var body: some View {
        // Side by side.
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // The mark.
            mark
                // Lined up.
                .frame(width: 16)
                // The words say it too.
                .accessibilityHidden(true)
            // The words.
            VStack(alignment: .leading, spacing: 2) {
                // What it is.
                Text(title)
                // What went wrong.
                if case .failed(let reasons) = progress, !reasons.isEmpty {
                    // Each on a line.
                    Text(reasons.joined(separator: "\n"))
                        // Smaller.
                        .font(.callout)
                        // Dimmed.
                        .foregroundStyle(.secondary)
                        // All of it.
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        // Read as one.
        .accessibilityElement(children: .combine)
        // With how it went.
        .accessibilityValue(value)
    }

    /// The mark in front.
    @ViewBuilder private var mark: some View {
        // Each state.
        switch progress {
        // Going on.
        case .working: ProgressView().controlSize(.mini)
        // Finished.
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        // Wrong.
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        // Left alone.
        case .skipped: Image(systemName: "minus.circle").foregroundStyle(.secondary)
        // Not yet.
        case .waiting, nil: Image(systemName: "circle").foregroundStyle(.tertiary)
        }
    }

    /// How it went, for VoiceOver.
    private var value: String {
        // Each state.
        switch progress {
        // Going on.
        case .working: String(localized: "In progress", bundle: .module)
        // Finished.
        case .done: String(localized: "Done", bundle: .module)
        // Wrong; the reason is read with the words.
        case .failed: String(localized: "Failed", bundle: .module)
        // Left alone.
        case .skipped: String(localized: "Skipped", bundle: .module)
        // Not yet.
        case .waiting, nil: ""
        }
    }

    /// What the part is, in words.
    private var title: String {
        // Each part.
        switch step {
        // Needs a password.
        case .helper: String(localized: "The helper for charging and fans, which needs your password", bundle: .module)
        // Other programs' files.
        case .changes:
            String(localized: "Lines in Claude Code's, Codex's and the Terminal's settings", bundle: .module)
        // At login.
        case .loginItem: String(localized: "Opening at login", bundle: .module)
        // Secrets.
        case .secrets: String(localized: "Passwords, keys and tokens in the Keychain", bundle: .module)
        // Files.
        case .files: String(localized: "Settings, histories, saved things and caches", bundle: .module)
        // What macOS allows.
        case .permissions: String(localized: "Permissions in System Settings", bundle: .module)
        // The app.
        case .app: String(localized: "The app itself", bundle: .module)
        }
    }
}
