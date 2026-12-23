// Foundation reads and writes JSON.
import Foundation
// NotchKit provides the island's messages.
import NotchKit

/// One line a program sends.
struct LocalAPIRequest: Decodable, Equatable, Sendable {
    /// What a program can ask for. There is nothing here that runs code, opens files or links, or reads
    /// anything of the user's, and there never should be.
    enum Command: String, Decodable, Sendable, CaseIterable {
        /// Says that the app is there.
        case status
        /// Shows a message.
        case show
        /// Takes a message down.
        case hide
    }

    /// How long a message's name may be.
    static let idLimit = 64

    /// The secret.
    let token: String
    /// What to do.
    let command: Command
    /// The message's name, to change it or take it down later.
    var id: String?
    /// The message's first line.
    var title: String?
    /// The rest of it.
    var message: String?
    /// Its SF Symbol.
    var symbol: String?
    /// How long it shows.
    var seconds: Double?
    /// How far something is, 0…1.
    var progress: Double?
}

/// The token alone, so a request is only looked at further once that's right.
struct LocalAPIKey: Decodable {
    /// The secret.
    let token: String
}

/// One line sent back.
struct LocalAPIReply: Encodable, Equatable, Sendable {
    /// Whether it worked.
    var ok: Bool
    /// Why it didn't.
    var error: String?
    /// The app, for `status`.
    var app: String?
    /// The app's version, for `status`.
    var version: String?
    /// The commands there are, for `status`.
    var commands: [String]?

    /// It worked.
    static let done = LocalAPIReply(ok: true)

    /// It didn't.
    /// - Parameter reason: Why, in English like the rest of the protocol.
    static func failed(_ reason: String) -> LocalAPIReply {
        // With the reason.
        LocalAPIReply(ok: false, error: reason)
    }

    /// The reply as a line of JSON.
    var line: Data {
        // Always in the same order.
        let encoder = JSONEncoder()
        // Easier to test and read.
        encoder.outputFormatting = .sortedKeys
        // Simple values always encode.
        return ((try? encoder.encode(self)) ?? Data(#"{"ok":false}"#.utf8)) + Data("\n".utf8)
    }
}
