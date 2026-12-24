// SwiftUI provides the views.
import SwiftUI

extension CoreSettingsPages {
    /// Feedback: writes an issue for GitHub, and the crash reports on this Mac (APP-09).
    /// - Parameters:
    ///   - crashLogs: The crash reports.
    ///   - services: Permissions and features, for the report about this Mac.
    static func feedback(_ crashLogs: CrashLogs, services: CoreSettingsServices) -> SettingsPage {
        // What the user is writing, shared by the rows; it's gone when the app quits.
        let draft = FeedbackDraft()
        // The heading of the first group.
        let write = String(localized: "Write an issue", bundle: .module)
        // The heading of the second.
        let crashes = String(localized: "Crash reports on this Mac", bundle: .module)
        // Build the page.
        return SettingsPage(
            id: CorePageID.feedback, title: String(localized: "Feedback", bundle: .module),
            systemImage: "bubble.left.and.exclamationmark.bubble.right", order: 70,
            rows: [
                // The form.
                SettingsRow(
                    id: "issue", title: String(localized: "Report a problem or suggest something", bundle: .module),
                    section: write,
                    keywords: ["bug", "issue", "github", "idea", "request", "contact", "support", "help"]
                ) { FeedbackFormRow(draft: draft) },
                // What goes along.
                SettingsRow(
                    id: "issueText", title: String(localized: "What GitHub gets", bundle: .module), section: write,
                    keywords: ["diagnostics", "preview", "privacy"]
                ) { FeedbackPreviewRow(draft: draft, services: services) },
                // Whether to keep crash reports.
                SettingsRow(
                    id: "keepsCrashLogs", title: String(localized: "Keep crash reports", bundle: .module),
                    section: crashes, keywords: ["crash", "log", "hang", "privacy"]
                ) {
                    // Says where they are.
                    SettingToggleRow(
                        settings: services.settings, key: FeedbackSettings.keepsCrashLogs,
                        title: String(localized: "Keep crash reports", bundle: .module),
                        detail: String(
                            localized:
                                "When BetterNotchOut crashes, macOS gives it a report. The last five stay on this Mac and are never sent.",
                            bundle: .module))
                },
                // Those there are.
                SettingsRow(
                    id: "crashLogs", title: String(localized: "Crash reports", bundle: .module), section: crashes,
                    keywords: ["crash", "log", "finder", "attach"]
                ) { CrashLogsRow(crashLogs: crashLogs) },
            ], settingPrefixes: ["feedback."])
    }
}

/// What it's about, a title and a text.
private struct FeedbackFormRow: View {
    /// What the user is writing.
    @Bindable var draft: FeedbackDraft

    /// Three controls below each other.
    var body: some View {
        // A problem or an idea.
        Picker(selection: $draft.kind) {
            // Something's wrong.
            Text("Something doesn't work", bundle: .module).tag(FeedbackDraft.Kind.problem)
            // Something's missing.
            Text("An idea", bundle: .module).tag(FeedbackDraft.Kind.idea)
        } label: {
            // The question.
            Text("It's about", bundle: .module)
        }
        // One line.
        TextField(text: $draft.title, prompt: Text("In one sentence", bundle: .module)) {
            // Its name.
            Text("Title", bundle: .module)
        }
        // Several lines.
        TextField(text: $draft.details, prompt: prompt, axis: .vertical) {
            // Its name.
            Text("Details", bundle: .module)
        }
        // Room to write.
        .lineLimit(5...12)
    }

    /// What helps most, depending on what it's about.
    private var prompt: Text {
        // Each kind.
        switch draft.kind {
        // To see it happen again.
        case .problem:
            Text("What did you do, what happened, and what did you expect?", bundle: .module)
        // To understand it.
        case .idea: Text("What would you like to do, and when?", bundle: .module)
        }
    }
}

/// The text as it will be, and the button that opens GitHub.
private struct FeedbackPreviewRow: View {
    /// What the user is writing.
    @Bindable var draft: FeedbackDraft
    /// For the report about this Mac.
    let services: CoreSettingsServices
    /// Whether the text had to go to the clipboard.
    @State private var isOnClipboard = false

    /// A switch, the text, and the button.
    var body: some View {
        // The report about this Mac.
        let diagnostics = Diagnostics(permissions: services.permissions, features: services.features).text
        // The whole issue.
        let text = draft.text(diagnostics: diagnostics)
        // Only problems need it.
        if draft.kind == .problem {
            // On or off.
            Toggle(isOn: $draft.hasDiagnostics) {
                // What it is.
                Text("Add diagnostics", bundle: .module)
                // What's in it, and what isn't.
                Text("Versions, permissions and which features are on. No names, files or accounts.", bundle: .module)
            }
        }
        // All of it, before anything leaves the Mac.
        if !text.isEmpty {
            // A few lines at a time.
            ScrollView {
                // As it is.
                Text(verbatim: text)
                    // Lines up.
                    .font(.caption.monospaced())
                    // From the left.
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Can be copied.
                    .textSelection(.enabled)
                    // Off the edges.
                    .padding(8)
            }
            // Never the whole page.
            .frame(maxHeight: 170)
            // A sheet of its own.
            .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 6))
            // For VoiceOver.
            .accessibilityLabel(Text("What GitHub gets", bundle: .module))
        }
        // The next step.
        VStack(alignment: .leading, spacing: 8) {
            // On the right, like in macOS's own forms.
            HStack {
                // What happens.
                note.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                // Between them.
                Spacer()
                // In the browser.
                Button {
                    open(text)
                } label: {
                    Text("Continue on GitHub…", bundle: .module)
                }
                // A title is needed.
                .disabled(!draft.isReady)
            }
        }
    }

    /// Says that nothing is sent yet, or that the text has to be pasted.
    private var note: Text {
        // Too long for a link.
        isOnClipboard
            ? Text("The text is too long for a link. It's on the clipboard: paste it into the form.", bundle: .module)
            : Text(
                "Opens GitHub's form in your browser with this text. Nothing is sent until you submit it there, and issues are public.",
                bundle: .module)
    }

    /// Opens GitHub's form.
    /// - Parameter text: The issue's text.
    private func open(_ text: String) {
        // Always possible.
        guard let link = draft.link(text: text) else { return }
        // The rest by hand.
        isOnClipboard = link.needsPaste
        // Onto the clipboard.
        if link.needsPaste {
            // Nothing else stays on it.
            NSPasteboard.general.clearContents()
            // As plain text.
            NSPasteboard.general.setString(text, forType: .string)
        }
        // In the browser.
        NSWorkspace.shared.open(link.url)
    }
}

/// The crash reports there are.
private struct CrashLogsRow: View {
    /// The reports.
    let crashLogs: CrashLogs

    /// One line each, or a word that there are none.
    var body: some View {
        // Together.
        Group {
            // The good case.
            if crashLogs.logs.isEmpty {
                // Said.
                Text("There are none.", bundle: .module).foregroundStyle(.secondary)
            } else {
                // The newest first.
                ForEach(crashLogs.logs) { log in
                    // When, and a button.
                    LabeledContent {
                        // To drag it into the issue, or to read it.
                        Button {
                            // In its folder.
                            NSWorkspace.shared.activateFileViewerSelecting([log.file])
                        } label: {
                            Text("Show in Finder", bundle: .module)
                        }
                    } label: {
                        // The day and time.
                        Text(log.date.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                // All at once.
                HStack {
                    // What to do with them.
                    Text("Drag one into the form on GitHub to add it to an issue.", bundle: .module)
                        // Quiet.
                        .font(.callout).foregroundStyle(.secondary)
                    // Between them.
                    Spacer()
                    // They're only in the way after a fix.
                    Button {
                        crashLogs.deleteAll()
                    } label: {
                        Text("Delete All", bundle: .module)
                    }
                }
            }
        }
        // There may be a new one since the page was open last.
        .onAppear { crashLogs.refresh() }
    }
}
