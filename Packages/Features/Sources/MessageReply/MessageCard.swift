// AppKit provides the pasteboard and pictures.
import AppKit
// NotchKit provides the person's picture.
import NotchKit
// NotchUI provides the island's theme.
import NotchUI
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the views.
import SwiftUI
// SystemBridge provides the message.
import SystemBridge

/// One message on the island, and the answer being typed.
@MainActor
@Observable
final class MessageCardModel {
    /// How the answer is doing.
    enum Sending: Equatable {
        /// Not sent.
        case idle
        /// On its way.
        case sending
        /// Sent.
        case sent
        /// It didn't work.
        case failed(String)
    }

    /// Names the card's popup, so a newer message goes into the card that's up instead of replacing it.
    let id = UUID()
    /// The message: the newest one of its conversation.
    private(set) var message: IncomingMessage
    /// Who wrote it, if they're in Contacts.
    private(set) var person: Person?
    /// Their picture, if there is one.
    private(set) var picture: NSImage?
    /// The code in it, if there is one.
    private(set) var code: String?
    /// The answer.
    var reply = ""
    /// How it's doing.
    var sending = Sending.idle
    /// The number of the message it was sent for, once it was.
    private var answered: Int64?
    /// Whether the code was copied.
    var didCopy = false
    /// When its newest message came to the island.
    @ObservationIgnored var cameAt = Date.distantPast

    /// Sends the answer.
    @ObservationIgnored var onSend: @MainActor (String) -> Void = { _ in }
    /// Opens the conversation.
    @ObservationIgnored var onOpen: @MainActor () -> Void = {}
    /// Copies the code.
    @ObservationIgnored var onCopy: @MainActor (String) -> Void = { _ in }

    /// Describes a message.
    /// - Parameters:
    ///   - message: The message.
    ///   - person: Who wrote it, if they're in Contacts.
    init(message: IncomingMessage, person: Person?) {
        // Kept.
        self.message = message
        // With everything that follows from it.
        show(message, from: person)
    }

    /// Shows a newer message of the same conversation. The answer, and how sending it goes, stay as they are.
    /// - Parameters:
    ///   - message: The message.
    ///   - person: Who wrote it, if they're in Contacts.
    func show(_ message: IncomingMessage, from person: Person?) {
        // Kept.
        self.message = message
        // Kept; in a group it may be somebody else than before.
        self.person = person
        // Their picture.
        picture = person?.picture.flatMap(NSImage.init(data:))
        // Its code. The one before goes with its message.
        code = OneTimeCode.find(in: message.text)
        // Nobody has copied this one.
        didCopy = false
    }

    /// Who wrote it: their name, or their number.
    var sender: String {
        // Contacts knows the name.
        person?.name ?? message.handle
    }

    /// The first line: who, and in which group.
    var heading: String {
        // Only named groups have something to add.
        guard let group = message.groupName, !group.isEmpty else { return sender }
        // Both.
        return "\(sender) · \(group)"
    }

    /// What it says, or that it's a picture or file.
    var text: String {
        // A picture alone has no words.
        message.text.isEmpty ? String(localized: "Sent an attachment", bundle: .texts) : message.text
    }

    /// Why the answer didn't go out, if it didn't.
    var failure: String? {
        // Only then.
        if case .failed(let reason) = sending { reason } else { nil }
    }

    /// Whether this message came after the answer was sent, so it hasn't been answered.
    var isNewerThanAnswer: Bool {
        // The one that was answered was read.
        message.id != answered
    }

    /// Whether somebody has begun an answer, so the card mustn't go by itself.
    var isBeingAnswered: Bool {
        // Typed, on its way, or refused.
        !reply.isEmpty || sending != .idle
    }

    /// Whether there's something to send and nothing on its way.
    var canSend: Bool {
        // More than spaces.
        !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && sending != .sending && sending != .sent
    }

    /// Sends the answer, once.
    func send() {
        // Something to send.
        guard canSend else { return }
        // To this message.
        answered = message.id
        // On its way.
        sending = .sending
        // As typed.
        onSend(reply)
    }
}

/// A message with a field to answer it.
struct MessageCard: View {
    /// The card's size.
    static let size = CGSize(width: 440, height: 122)

    /// The message.
    @Bindable var model: MessageCardModel
    /// Whether the field has the keyboard.
    @FocusState private var isTyping: Bool
    /// Whether it had the keyboard when the answer was sent. The same card may be up on another display.
    @State private var wasTyping = false
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The message, then the field.
    var body: some View {
        // Two parts.
        VStack(alignment: .leading, spacing: 8) {
            // The message opens its conversation.
            Button(action: model.onOpen) {
                // Picture and words.
                HStack(alignment: .top, spacing: 10) {
                    // Who.
                    CallPicture(
                        model.picture
                            ?? NSImage(systemSymbolName: "person.crop.circle.fill", accessibilityDescription: nil),
                        isPerson: true, size: 34)
                    // In words.
                    VStack(alignment: .leading, spacing: 1) {
                        // Who.
                        Text(verbatim: model.heading).font(theme.font(.body).weight(.semibold)).lineLimit(1)
                        // What. When the answer didn't go out there's only room for a line of it, if it's news at all.
                        if model.failure == nil || model.isNewerThanAnswer {
                            // The message.
                            Text(verbatim: model.text).font(theme.font(.body)).lineLimit(model.failure == nil ? 3 : 1)
                        }
                        // Why it didn't.
                        if let reason = model.failure {
                            // In red; the answer is still in the field.
                            Text(verbatim: reason).font(theme.font(.caption)).lineLimit(3)
                                // Like a warning.
                                .foregroundStyle(CallColors.hangUp)
                        }
                    }
                    // As wide as there is room.
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // All of it takes clicks.
                .contentShape(Rectangle())
            }
            // No button look.
            .buttonStyle(.plain)
            // What a click does.
            .accessibilityHint(Text("Opens the conversation in Messages", bundle: .texts))
            // At the bottom.
            Spacer(minLength: 0)
            // The answer.
            answer
        }
        // Bright.
        .foregroundStyle(theme.primary)
        // Away from the edges.
        .padding(.horizontal, 16).padding(.vertical, 10)
        // From the top.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The field and its buttons, or how sending went.
    private var answer: some View {
        // In a row.
        HStack(spacing: 6) {
            // Copies the code.
            if let code = model.code {
                // Says which.
                Button {
                    // Copied.
                    model.onCopy(code)
                    // Said.
                    model.didCopy = true
                } label: {
                    // Before and after.
                    if model.didCopy {
                        // Done.
                        Label {
                            Text("Copied", bundle: .texts)
                        } icon: {
                            Image(systemName: "checkmark")
                        }
                    } else {
                        // To do.
                        Label {
                            Text("Copy \(code)", bundle: .texts)
                        } icon: {
                            Image(systemName: "doc.on.doc")
                        }
                    }
                }
                // Stands out: it's what the message is for.
                .buttonStyle(IslandPillButtonStyle(isProminent: true))
            }
            // Sent, or still to write.
            if model.sending == .sent {
                // Done.
                IslandNote(Text("Sent", bundle: .texts))
            } else {
                // Whose message it answers.
                let name = Text("Reply to \(model.sender)", bundle: .texts)
                // The field.
                TextField(text: $model.reply, prompt: Text("Reply", bundle: .texts)) { name }
                    // For VoiceOver, which only gets to hear the prompt otherwise.
                    .accessibilityLabel(name)
                    // Drawn by us.
                    .textFieldStyle(.plain).font(theme.font(.body))
                    // Follows the keyboard.
                    .focused($isTyping)
                    // Return sends.
                    .onSubmit(send)
                    // Room around the words.
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    // A quiet field.
                    .background(Capsule().fill(theme.subtle))
                    // Not while it's on its way.
                    .disabled(model.sending == .sending)
                    // That takes the keyboard out of the field. It goes back in to try again.
                    .onChange(of: model.failure) { _, failure in if failure != nil, wasTyping { isTyping = true } }
                // The button.
                CallButton(
                    "arrow.up", label: String(localized: "Send", bundle: .texts),
                    color: model.canSend ? theme.accent : nil, size: 24, action: send
                )
                // Something to send.
                .disabled(!model.canSend)
            }
        }
    }

    /// Sends the answer.
    private func send() {
        // Where the keyboard is.
        wasTyping = isTyping
        // On its way.
        model.send()
    }
}
