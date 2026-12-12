// Foundation provides NSDataDetector and Calendar.
import Foundation

/// A task typed into the quick-add field: the title and the due date found in the text.
struct QuickAddDraft: Equatable, Sendable {
    /// What to do, with the date words taken out.
    var title: String
    /// When it's due, or nil when no date was typed. Day-only dates are the start of that day.
    var due: Date?
    /// Whether a time of day was typed.
    var hasTime: Bool
}

/// Reads a title and a due date out of plain language ("Call the bank tomorrow at 10am"), so the
/// field can preview the date before anything is added (CAL-07).
///
/// Dates are found by the system's own data detector, which follows the user's language and
/// region. Nothing leaves the Mac.
struct QuickAddParser {
    /// The system's date finder; nil if it couldn't be made.
    private let detector: NSDataDetector?
    /// The calendar that decides where a day starts.
    private let calendar: Calendar

    /// Words that join a title to its date ("on Friday", "by 5pm"), dropped with the date.
    static let connectors: Set<String> = ["on", "at", "by", "due", "for", "in", "from", "until", "before"]

    /// Creates a parser.
    /// - Parameter calendar: The calendar that decides where a day starts.
    init(calendar: Calendar = .current) {
        // Dates only.
        detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
        // Keep the calendar.
        self.calendar = calendar
    }

    /// The draft for some typed text, or nil when the text is blank.
    /// - Parameter text: What the user typed.
    func parse(_ text: String) -> QuickAddDraft? {
        // Drop surrounding spaces and line breaks.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing typed.
        guard !trimmed.isEmpty else { return nil }
        // The text as NSString, for NSRange work.
        let string = trimmed as NSString
        // The first date in the text.
        let match = detector?.firstMatch(in: trimmed, options: [], range: NSRange(location: 0, length: string.length))
        // No date: the whole text is the title.
        guard let match, let date = match.date else { return QuickAddDraft(title: trimmed, due: nil, hasTime: false) }
        // The words before the date, without a trailing joining word.
        let before = Self.droppingTrailingConnector(string.substring(to: match.range.location))
        // The words after the date.
        let after = string.substring(from: match.range.location + match.range.length)
        // Glue them back together, tidied.
        let title = Self.tidy(before + " " + after)
        // Only a date was typed: keep it as the title rather than add an empty task.
        guard !title.isEmpty else { return QuickAddDraft(title: trimmed, due: nil, hasTime: false) }
        // Whether the date words name a time of day.
        let hasTime = Self.mentionsTime(string.substring(with: match.range))
        // Day-only dates start at midnight; timed ones keep their time.
        let due = hasTime ? date : calendar.startOfDay(for: date)
        // The draft.
        return QuickAddDraft(title: title, due: due, hasTime: hasTime)
    }

    /// Removes a joining word ("on", "by"…) from the end of some text.
    /// - Parameter text: The words before the date.
    static func droppingTrailingConnector(_ text: String) -> String {
        // Split into words.
        var words = text.split(whereSeparator: \.isWhitespace)
        // Drop the last word if it only joins the title to the date.
        if let last = words.last, connectors.contains(last.lowercased()) {
            // Remove it.
            words.removeLast()
        }
        // Back to text.
        return words.joined(separator: " ")
    }

    /// Collapses runs of spaces and trims spaces and stray punctuation from both ends.
    /// - Parameter text: The text to tidy.
    static func tidy(_ text: String) -> String {
        // Single spaces between words.
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // Spaces, commas and dashes left at the ends by the cut.
        return collapsed.trimmingCharacters(in: CharacterSet(charactersIn: " ,;-–—"))
    }

    /// Whether date words name a time of day ("5pm", "17:30", "noon", "tonight", "in 2 hours").
    /// - Parameter phrase: The words the detector read as a date.
    static func mentionsTime(_ phrase: String) -> Bool {
        // Clock times, named times of day and "in N minutes/hours".
        let pattern =
            #"\b\d{1,2}(:\d{2})?\s*(a\.?m\.?|p\.?m\.?)|\b\d{1,2}[:.]\d{2}\b|\b(noon|midnight|morning|afternoon|evening|tonight)\b|\bin\s+\d+\s*(minutes?|mins?|hours?|hrs?)\b"#
        // Case-insensitive search.
        return phrase.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
