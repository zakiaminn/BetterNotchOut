// Foundation provides string trimming.
import Foundation
// NotchKit provides SettingValue.
import NotchKit

/// How a quick message is sent (HOME-11).
package enum MessageService: String, CaseIterable, Sendable, SettingValue {
    /// Apple's own messaging, to a phone number or an Apple Account email.
    case iMessage = "imessage"
    /// A text message relayed through the user's iPhone (Text Message Forwarding); phone numbers only.
    case sms

    /// The service's name in the Messages scripting dictionary.
    var scriptName: String {
        // One constant per service.
        switch self {
        // iMessage.
        case .iMessage: "iMessage"
        // SMS.
        case .sms: "SMS"
        }
    }
}

/// Builds the AppleScript that sends a quick message through Messages (HOME-11).
///
/// The recipient and the text are escaped for AppleScript strings, so nothing typed can end a
/// string or change the script.
package enum MessagesScript {
    /// The script that sends `text` to `handle` over `service`.
    /// - Parameters:
    ///   - text: The message; surrounding blank lines are dropped.
    ///   - handle: A phone number or email address.
    ///   - service: iMessage or SMS.
    package static func make(text: String, handle: String, service: MessageService) -> String {
        // The recipient as a literal.
        let handleLiteral = quoted(handle)
        // The message as a literal.
        let textLiteral = quoted(text.trimmingCharacters(in: .whitespacesAndNewlines))
        // The script: pick the account for the service, find the person on it, send.
        return """
            tell application "Messages"
            set targetAccount to 1st account whose service type = \(service.scriptName)
            set targetParticipant to participant \(handleLiteral) of targetAccount
            send \(textLiteral) to targetParticipant
            end tell
            """
    }

    /// The text as an AppleScript string literal, quotes included: backslashes and double quotes
    /// are escaped, and line breaks and tabs become `\n`, `\r` and `\t`, so the literal is always
    /// one line.
    /// - Parameter text: Any text.
    package static func quoted(_ text: String) -> String {
        // The escaped characters so far.
        var result = "\""
        // One character at a time.
        for character in text {
            // Pick the escape, if it needs one.
            switch character {
            // A backslash would start an escape.
            case "\\": result += "\\\\"
            // A quote would end the string.
            case "\"": result += "\\\""
            // A tab.
            case "\t": result += "\\t"
            // A carriage return on its own.
            case "\r": result += "\\r"
            // Any other line break (\n, \r\n, U+2028…) becomes a line feed.
            case _ where character.isNewline: result += "\\n"
            // Everything else is safe as it is.
            default: result.append(character)
            }
        }
        // Close the string.
        return result + "\""
    }
}
