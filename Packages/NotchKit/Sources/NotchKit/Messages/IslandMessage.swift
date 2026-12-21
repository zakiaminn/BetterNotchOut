// AppKit knows the symbols.
import AppKit

/// Why a message can't be shown.
public enum IslandMessageError: Error, Equatable, LocalizedError {
    /// There's nothing to show.
    case noTitle
    /// The title has more than 120 characters.
    case titleTooLong
    /// The message has more than 500 characters.
    case messageTooLong
    /// It should show for less than 1 or more than 10 seconds.
    case badDuration
    /// The user hasn't allowed messages from links and Shortcuts.
    case notAllowed
    /// Too many in a short time.
    case tooMany

    /// What's wrong, in a sentence.
    public var errorDescription: String? {
        // Each one.
        switch self {
        // Empty.
        case .noTitle: String(localized: "The message needs a title.", bundle: .module)
        // Long.
        case .titleTooLong:
            // How long it may be.
            String(localized: "The title can have at most \(IslandMessage.titleLimit) characters.", bundle: .module)
        // Long.
        case .messageTooLong:
            // How long it may be.
            String(localized: "The message can have at most \(IslandMessage.textLimit) characters.", bundle: .module)
        // Short or long.
        case .badDuration: String(localized: "A message can show for 1 to 10 seconds.", bundle: .module)
        // Off.
        case .notAllowed:
            // Where to turn it on.
            String(
                localized: "Turn on Links and Shortcuts in BetterNotchOut's settings to show messages.",
                bundle: .module)
        // Slow down.
        case .tooMany: String(localized: "Too many messages. Try again in a moment.", bundle: .module)
        }
    }
}

/// Words somebody outside the app wants on the island: a link, a Shortcut or a program (NOTI-08).
///
/// It's only ever text and a symbol. Nothing in it is run, opened or loaded, and it always says where
/// it came from, so a web page's link can't pass for a message of the Mac's own.
public struct IslandMessage: Equatable, Sendable {
    /// Where a message came from.
    public enum Source: Equatable, Sendable {
        /// A `betternotchout://show` link.
        case link
        /// The Shortcuts app.
        case shortcut
        /// A program that uses the local API.
        case program

        /// In words, for the island.
        var label: String {
            // Each one.
            switch self {
            // A link.
            case .link: String(localized: "From a link", bundle: .module)
            // A Shortcut.
            case .shortcut: String(localized: "From Shortcuts", bundle: .module)
            // A program.
            case .program: String(localized: "From a program on this Mac", bundle: .module)
            }
        }
    }

    /// How long a title may be.
    public static let titleLimit = 120
    /// How long the text may be.
    public static let textLimit = 500
    /// How long a message may show, in seconds.
    public static let durations: ClosedRange<Double> = 1...10
    /// How long it shows when nobody says.
    public static let usualDuration: Double = 4
    /// The symbol when none is given, or a wrong one.
    public static let usualSymbol = "bubble.left.fill"

    /// The first line.
    public let title: String
    /// More, or empty.
    public let text: String
    /// An SF Symbol.
    public let symbol: String
    /// How long it shows, in seconds.
    public let seconds: Double
    /// How far something is, 0…1, for a bar; nil for none.
    public let progress: Double?

    /// Checks and cleans what was sent.
    /// - Parameters:
    ///   - title: The first line.
    ///   - text: More, if any.
    ///   - symbol: An SF Symbol's name, if any; an unknown one is replaced.
    ///   - seconds: How long it shows.
    ///   - progress: How far something is, 0…1.
    public init(
        title: String, text: String? = nil, symbol: String? = nil, seconds: Double? = nil, progress: Double? = nil
    ) throws(IslandMessageError) {
        // One line without anything invisible.
        let title = Self.clean(title, keepsLines: false)
        // Lines may stay.
        let text = Self.clean(text ?? "", keepsLines: true)
        // Something to say.
        guard !title.isEmpty else { throw .noTitle }
        // Not too much.
        guard title.count <= Self.titleLimit else { throw .titleTooLong }
        // Not too much.
        guard text.count <= Self.textLimit else { throw .messageTooLong }
        // Not a number, or out of range.
        guard Self.durations.contains(seconds ?? Self.usualDuration) else { throw .badDuration }
        // Kept.
        self.title = title
        // Kept.
        self.text = text
        // One that exists.
        self.symbol = symbol.flatMap { Self.isSymbol($0) ? $0 : nil } ?? Self.usualSymbol
        // Kept.
        self.seconds = seconds ?? Self.usualDuration
        // Within the bar.
        self.progress = progress.flatMap { $0.isFinite ? min(max($0, 0), 1) : nil }
    }

    /// Removes what can't be seen or changes how the rest reads: control characters, and marks that
    /// turn the writing direction around.
    /// - Parameters:
    ///   - text: What was sent.
    ///   - keepsLines: Whether line breaks stay; else they become spaces.
    static func clean(_ text: String, keepsLines: Bool) -> String {
        // The marks.
        let turning: Set<Unicode.Scalar> = [
            // Overrides and embeddings.
            "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}",
            // Isolates.
            "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}",
        ]
        // One by one.
        let cleaned = text.unicodeScalars.reduce(into: String.UnicodeScalarView()) { result, scalar in
            // A line break or tab.
            if scalar == "\n" || scalar == "\t" || scalar == "\u{2028}" || scalar == "\u{2029}" {
                // As a break or a space.
                result.append(keepsLines && scalar != "\t" ? "\n" : " ")
            } else if scalar.properties.generalCategory != .control, !turning.contains(scalar) {
                // As it is.
                result.append(scalar)
            }
        }
        // Without space around it.
        return String(cleaned).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether macOS has a symbol. The name is checked first, so nothing else is ever looked up.
    /// - Parameter name: The name.
    private static func isSymbol(_ name: String) -> Bool {
        // Lowercase words and numbers with dots.
        name.wholeMatch(of: /[a-z0-9.]{1,60}/) != nil
            && NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
    }

    /// The message a `betternotchout://show?title=…&message=…` link carries. Every other link is
    /// refused: there is nothing else a link can do.
    /// - Parameter url: The link.
    public init?(link url: URL) throws(IslandMessageError) {
        // Ours, and the one thing links may do.
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.scheme?.lowercased() == "betternotchout",
            parts.host?.lowercased() == "show", ["", "/"].contains(parts.path)
        else { return nil }
        // A value by name; the first one counts.
        func value(_ name: String) -> String? {
            // Decoded.
            parts.queryItems?.first { $0.name == name }?.value
        }
        // A time that isn't a number is as wrong as one that's too long.
        let seconds: Double? =
            if let text = value("seconds") {
                // Out of range when unreadable.
                Double(text) ?? 0
            } else {
                // Not given.
                nil
            }
        // Checked like any other.
        try self.init(title: value("title") ?? "", text: value("message"), symbol: value("symbol"), seconds: seconds)
    }

    /// The message as a popup.
    /// - Parameters:
    ///   - source: Where it came from.
    ///   - group: A newer message of the same group takes its place.
    ///   - id: The popup's ID.
    @MainActor public func popup(from source: Source, group: String? = nil, id: UUID = UUID()) -> IslandPopup {
        // Its own card.
        IslandPopup(
            systemImage: symbol, title: title, duration: seconds, group: group, alert: .links,
            card: IslandPopupCard(size: IslandMessageCard.size(for: self)) {
                // Words only.
                IslandMessageCard(message: self, source: source)
            }, id: id)
    }
}
