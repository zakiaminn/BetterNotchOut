// Foundation provides text search.
import Foundation
// QuickMessage provides the script pieces.
import QuickMessage
// SystemBridge provides the messages.
import SystemBridge

/// Finds the code in a message that signs you in somewhere ("Your code is 123456").
enum OneTimeCode {
    /// Words such messages have, in the languages macOS is used in most.
    private static let hints = [
        "code", "passcode", "otp", "pin", "verif", "einmal", "código", "codigo", "codice", "kod", "код", "コード", "验证码",
        "驗證碼", "인증", "kode", "koodi", "tan ",
    ]
    /// Four to eight digits, maybe in two halves, or Google's "G-123456"; not part of a longer number,
    /// a price or a date.
    private static let pattern = #"(?<![\d.,:/+\-])(?:G-)?(?:\d{3}[ \-]\d{3}|\d{4,8})(?![\d:/]|[.,]\d)"#

    /// The code without spaces, or nil when there is none.
    /// - Parameter text: The message.
    static func find(in text: String) -> String? {
        // Without capitals.
        let lowercase = text.lowercased()
        // Only in a message about one: other numbers aren't worth a button.
        guard hints.contains(where: lowercase.contains),
            let match = text.range(of: pattern, options: .regularExpression)
        else { return nil }
        // Digits only.
        return text[match].filter(\.isNumber)
    }
}

/// Builds the scripts that answer in a conversation.
enum ReplyScript {
    /// Sends to the conversation a message came from, also a group.
    /// - Parameters:
    ///   - text: The answer.
    ///   - message: The message.
    static func toConversation(_ text: String, answering message: IncomingMessage) -> String {
        // Both texts are escaped, so nothing typed or received can change the script.
        """
        tell application "Messages"
        send \(MessagesScript.quoted(text)) to chat id \(MessagesScript.quoted(message.chatID))
        end tell
        """
    }

    /// Sends to the person, for when Messages doesn't know the conversation by that name; nil for a
    /// group, which has no one person.
    /// - Parameters:
    ///   - text: The answer.
    ///   - message: The message.
    static func toPerson(_ text: String, answering message: IncomingMessage) -> String? {
        // People only.
        guard message.groupName == nil else { return nil }
        // The same service it came with.
        return MessagesScript.make(
            text: text, handle: message.handle, service: message.service == "iMessage" ? .iMessage : .sms)
    }
}
