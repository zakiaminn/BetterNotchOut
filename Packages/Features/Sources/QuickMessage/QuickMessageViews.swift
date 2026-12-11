// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The Quick Message tab: who it goes to, the service, the text, and Send with a confirmation.
struct QuickMessageTabView: View {
    /// The shared state.
    @Bindable var model: QuickMessageModel
    /// Starts async work in the feature's ledger.
    let run: @MainActor (@escaping @MainActor () async -> Void) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Recipient row, contact choices, message, send row.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 6) {
            // "To", the field and the service.
            HStack(spacing: 6) {
                // The label.
                Text("To:", bundle: .module)
                    // Caption size.
                    .font(theme.font(.caption))
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
                // A number, an address or a name.
                TextField(text: $model.recipientText) {
                    // Placeholder.
                    Text("Name, phone number or email", bundle: .module)
                }
                // No bezel on the dark island.
                .textFieldStyle(.plain)
                // Body size.
                .font(theme.font(.body))
                // iMessage or SMS.
                Picker(selection: $model.service) {
                    // iMessage.
                    Text("iMessage", bundle: .module).tag(MessageService.iMessage)
                    // SMS.
                    Text("SMS", bundle: .module).tag(MessageService.sms)
                } label: {
                    // Hidden label for VoiceOver.
                    Text("Send as", bundle: .module)
                }
                // Two segments.
                .pickerStyle(.segmented)
                // No visible label.
                .labelsHidden()
                // Small.
                .controlSize(.small)
                // Only as wide as needed.
                .fixedSize()
            }
            // Contacts for a typed name, or the access button.
            QuickMessageLookupView(model: model, run: run)
            // A faint line.
            Divider().overlay(theme.subtle)
            // The message.
            TextField(text: $model.message, axis: .vertical) {
                // Placeholder.
                Text("Message", bundle: .module)
            }
            // No bezel on the dark island.
            .textFieldStyle(.plain)
            // Body size.
            .font(theme.font(.body))
            // A few lines before it scrolls.
            .lineLimit(1...4)
            // Push the send row down.
            Spacer(minLength: 0)
            // Status and Send, or the confirmation.
            QuickMessageSendRow(model: model, run: run)
        }
    }
}

/// Contact choices for a typed name, or the button that allows Contacts.
struct QuickMessageLookupView: View {
    /// The shared state.
    let model: QuickMessageModel
    /// Starts async work in the feature's ledger.
    let run: @MainActor (@escaping @MainActor () async -> Void) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// One view per lookup state.
    var body: some View {
        // A contact is picked: show who.
        if let chosen = model.chosen {
            // Name and handle.
            Text("\(chosen.name) · \(chosen.handle.value)")
                // Caption size.
                .font(theme.font(.caption))
                // Accent, so it reads as resolved.
                .foregroundStyle(theme.accent)
                // One line.
                .lineLimit(1)
        } else {
            // Pick by state.
            switch model.lookup {
            // Nothing to show.
            case .idle:
                // Empty.
                EmptyView()
            // Contacts not allowed.
            case .needsAccess:
                // Explanation and button.
                HStack(spacing: 6) {
                    // Why.
                    Text("Allow Contacts to find people by name.", bundle: .module)
                        // Caption size.
                        .font(theme.font(.caption))
                        // Dimmed.
                        .foregroundStyle(theme.secondary)
                    // The button.
                    Button {
                        // Already refused: macOS won't ask again, so open the pane.
                        if model.accessWasDenied {
                            // Privacy & Security → Contacts.
                            model.openPrivacySettings()
                        } else {
                            // macOS's own prompt.
                            run {
                                // Ask, then search.
                                await model.requestContactsAccess()
                            }
                        }
                    } label: {
                        // "Allow" or "Open System Settings".
                        model.accessWasDenied
                            ? Text("Open System Settings", bundle: .module) : Text("Allow", bundle: .module)
                    }
                    // Small.
                    .controlSize(.small)
                }
            // Searching.
            case .searching:
                // A tiny spinner.
                ProgressView()
                    // Small.
                    .controlSize(.mini)
            // Results.
            case .done:
                // Found nobody.
                if model.matches.isEmpty {
                    // Say so.
                    Text("No contact with that name.", bundle: .module)
                        // Caption size.
                        .font(theme.font(.caption))
                        // Dimmed.
                        .foregroundStyle(theme.secondary)
                } else {
                    // One button per number or address, scrolling sideways.
                    ScrollView(.horizontal) {
                        // A row.
                        HStack(spacing: 6) {
                            // Each contact.
                            ForEach(model.matches) { card in
                                // Each way to reach them.
                                ForEach(card.handles) { handle in
                                    // Pick it.
                                    Button {
                                        // Use this number or address.
                                        model.choose(card, handle: handle)
                                    } label: {
                                        // "Anna Smith · mobile".
                                        Text(handle.label.isEmpty ? card.name : "\(card.name) · \(handle.label)")
                                            // Caption size.
                                            .font(theme.font(.caption))
                                    }
                                    // Small.
                                    .controlSize(.small)
                                    // The number or address on hover.
                                    .help(handle.value)
                                }
                            }
                        }
                    }
                    // No scroll bar over the island.
                    .scrollIndicators(.never)
                }
            // The search failed.
            case .failed(let message):
                // The reason.
                Text(message)
                    // Caption size.
                    .font(theme.font(.caption))
                    // Stands out.
                    .foregroundStyle(.orange)
            }
        }
    }
}

/// The status line and Send, or "Send to … by iMessage?" with Cancel and Send.
struct QuickMessageSendRow: View {
    /// The shared state.
    let model: QuickMessageModel
    /// Starts async work in the feature's ledger.
    let run: @MainActor (@escaping @MainActor () async -> Void) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// One row.
    var body: some View {
        // A row.
        HStack(spacing: 8) {
            // The confirmation replaces the status.
            if model.phase == .confirming {
                // What's about to happen.
                confirmationText
                    // Caption size.
                    .font(theme.font(.caption))
                    // Bright, so it's read.
                    .foregroundStyle(theme.primary)
                    // One or two lines.
                    .lineLimit(2)
                // Push the buttons right.
                Spacer(minLength: 4)
                // Back out.
                Button {
                    // Nothing is sent.
                    model.cancelSend()
                } label: {
                    // Label.
                    Text("Cancel", bundle: .module)
                }
                // Small.
                .controlSize(.small)
                // Escape backs out.
                .keyboardShortcut(.cancelAction)
                // Really send.
                Button {
                    // Run the script.
                    run {
                        // Send it.
                        await model.confirmSend()
                    }
                } label: {
                    // Label.
                    Text("Send", bundle: .module)
                }
                // Small.
                .controlSize(.small)
                // Return confirms.
                .keyboardShortcut(.defaultAction)
            } else {
                // How things stand.
                statusText
                    // Caption size.
                    .font(theme.font(.caption))
                    // Up to two lines.
                    .lineLimit(2)
                // Push the button right.
                Spacer(minLength: 4)
                // Ask to send; nothing goes until confirmed.
                Button {
                    // Show the confirmation.
                    model.askToSend()
                } label: {
                    // Label.
                    Text("Send…", bundle: .module)
                }
                // Small.
                .controlSize(.small)
                // Only when everything's in place.
                .disabled(!model.canSend)
            }
        }
    }

    /// "Send to Anna Smith (+15550109999) by iMessage?", one sentence per service.
    private var confirmationText: Text {
        // Who.
        let recipient = model.recipientDescription
        // One sentence per service, so translators see whole sentences.
        switch model.service {
        // iMessage.
        case .iMessage: return Text("Send to \(recipient) by iMessage?", bundle: .module)
        // SMS.
        case .sms: return Text("Send to \(recipient) by SMS?", bundle: .module)
        }
    }

    /// A problem, the last result, or nothing.
    @ViewBuilder private var statusText: some View {
        // A setup problem comes first.
        if let problem = model.problem {
            // In orange.
            Text(problem).foregroundStyle(.orange)
        } else {
            // Pick by phase.
            switch model.phase {
            // Running.
            case .sending:
                // Sending…
                Text("Sending…", bundle: .module).foregroundStyle(theme.secondary)
            // Done.
            case .sent:
                // Sent.
                Text("Sent.", bundle: .module).foregroundStyle(theme.accent)
            // Failed.
            case .failed(let message):
                // The reason.
                Text(message).foregroundStyle(.orange)
            // Writing or confirming: nothing to say.
            case .composing, .confirming:
                // Empty.
                EmptyView()
            }
        }
    }
}
