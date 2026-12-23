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

    /// The message.
    let message: IncomingMessage
    /// Who wrote it.
    let sender: String
    /// Their picture, if there is one.
    let picture: NSImage?
    /// The code in it, if there is one.
    let code: String?
    /// The answer.
    var reply = ""
    /// How it's doing.
    var sending = Sending.idle
    /// Whether the code was copied.
    var didCopy = false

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
        // Their name, or their number.
        sender = person?.name ?? message.handle
        // Their picture.
        picture = person?.picture.flatMap(NSImage.init(data:))
        // Its code.
        code = OneTimeCode.find(in: message.text)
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
        message.text.isEmpty ? String(localized: "Sent an attachment", bundle: .module) : message.text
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
                        // What, or why the answer didn't go out.
                        if case .failed(let reason) = model.sending {
                            // In red; the answer is still in the field.
                            Text(verbatim: reason).font(theme.font(.caption)).lineLimit(3)
                                // Like a warning.
                                .foregroundStyle(CallColors.hangUp)
                        } else {
                            // The message.
                            Text(verbatim: model.text).font(theme.font(.body)).lineLimit(3)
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
            .accessibilityHint(Text("Opens the conversation in Messages", bundle: .module))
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
                            Text("Copied", bundle: .module)
                        } icon: {
                            Image(systemName: "checkmark")
                        }
                    } else {
                        // To do.
                        Label {
                            Text("Copy \(code)", bundle: .module)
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
                IslandNote(Text("Sent", bundle: .module))
            } else {
                // The field.
                TextField(text: $model.reply, prompt: Text("Reply", bundle: .module)) {
                    // For VoiceOver.
                    Text("Reply to \(model.sender)", bundle: .module)
                }
                // Drawn by us.
                .textFieldStyle(.plain).font(theme.font(.body))
                // Follows the keyboard.
                .focused($isTyping)
                // Return sends.
                .onSubmit(model.send)
                // Room around the words.
                .padding(.horizontal, 10).padding(.vertical, 4)
                // A quiet field.
                .background(Capsule().fill(theme.subtle))
                // Not while it's on its way.
                .disabled(model.sending == .sending)
                // The button.
                CallButton(
                    "arrow.up", label: String(localized: "Send", bundle: .module),
                    color: model.canSend ? theme.accent : nil, size: 24, action: model.send
                )
                // Something to send.
                .disabled(!model.canSend)
            }
        }
    }
}
