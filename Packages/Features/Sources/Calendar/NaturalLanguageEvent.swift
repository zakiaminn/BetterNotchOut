// Foundation provides NSDataDetector and regular expressions.
import Foundation

/// An event read from a sentence such as "Lunch with Sam tomorrow at 1pm for 90 min" (CAL-02).
struct ParsedEvent: Equatable, Sendable {
    /// What's left of the sentence once the date and duration are taken out.
    var title: String
    /// When it starts.
    var start: Date
    /// When it ends.
    var end: Date
    /// Whether it lasts the whole day (no time was given, or "all day" was).
    var isAllDay: Bool
}

/// Reads an event's title, date, time and length from one line of text, for the editor's
/// natural-language field and its live preview.
enum NaturalLanguageEvent {
    /// Parses a line; nil when it holds no date.
    /// - Parameters:
    ///   - text: What the user typed.
    ///   - now: The moment "today" and "tomorrow" are relative to.
    ///   - defaultDuration: How long a timed event lasts when the text doesn't say.
    ///   - calendar: The calendar for day arithmetic.
    static func parse(
        _ text: String, now: Date = Date(), defaultDuration: TimeInterval = 3_600, calendar: Calendar = .current
    ) -> ParsedEvent? {
        // The text as typed.
        var remaining = text
        // An explicit "for 90 min" / "for an hour" length, taken out of the text.
        let explicitDuration = takeDuration(from: &remaining)
        // "all day" forces an all-day event, and is taken out too.
        let saysAllDay = take(#"\ball[- ]day\b"#, from: &remaining)
        // Find a date in what's left.
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else {
            // No detector, no dates.
            return nil
        }
        // The whole remaining text.
        let range = NSRange(remaining.startIndex..., in: remaining)
        // The first date mentioned.
        guard let match = detector.firstMatch(in: remaining, options: [], range: range), let detected = match.date,
            let matchRange = Range(match.range, in: remaining)
        else { return nil }
        // The words that named the date.
        let phrase = String(remaining[matchRange])
        // Whether those words gave a time of day.
        let hasTime = mentionsTime(phrase)
        // Take the date words out of the title.
        remaining.removeSubrange(matchRange)
        // All day when asked, or when only a day was given.
        let isAllDay = saysAllDay || !hasTime
        // Start of the event.
        let start = isAllDay ? calendar.startOfDay(for: detected) : detected
        // The length: explicit, the detector's own range ("from 2 to 4pm"), or the default.
        let length: TimeInterval
        // Pick the length.
        if let explicitDuration {
            // "for 90 min".
            length = explicitDuration
        } else if match.duration > 0 {
            // "2–4pm".
            length = match.duration
        } else {
            // A day, or the default meeting length.
            length = isAllDay ? 86_400 : defaultDuration
        }
        // All-day events end at a midnight.
        let end =
            isAllDay
            ? calendar.date(byAdding: .day, value: max(Int((length / 86_400).rounded(.up)), 1), to: start)
                ?? start.addingTimeInterval(86_400)
            : start.addingTimeInterval(length)
        // A tidy title.
        let title = cleanTitle(remaining)
        // Done.
        return ParsedEvent(title: title, start: start, end: end, isAllDay: isAllDay)
    }

    /// Whether date words include a time of day ("3pm", "15:30", "noon", "at 9").
    /// - Parameter phrase: The words the detector matched.
    static func mentionsTime(_ phrase: String) -> Bool {
        // Lowercase for matching.
        let lower = phrase.lowercased()
        // Clock times, am/pm, and named times.
        let pattern =
            #"(\d{1,2}[:.]\d{2})|(\d\s*(am|pm|a\.m\.|p\.m\.))|\b(noon|midnight|morning|afternoon|evening|tonight)\b|\bat\s+\d"#
        // Search.
        return lower.range(of: pattern, options: .regularExpression) != nil
    }

    /// Takes "for 90 min", "for 1.5 hours", "for an hour", "for half an hour" out of the text.
    /// - Parameter text: The text, changed in place.
    /// - Returns: The length in seconds, if one was given.
    static func takeDuration(from text: inout String) -> TimeInterval? {
        // Spelled-out lengths first.
        let words: [(pattern: String, seconds: TimeInterval)] = [
            // Half an hour.
            (#"\bfor\s+half\s+an\s+hour\b"#, 1_800),
            // An hour.
            (#"\bfor\s+an?\s+hour\b"#, 3_600),
        ]
        // Try each.
        for entry in words {
            // Found and removed.
            if take(entry.pattern, from: &text) { return entry.seconds }
        }
        // "for <number> <unit>".
        let pattern = #"\bfor\s+(\d+(?:[.,]\d+)?)\s*(h|hr|hrs|hour|hours|m|min|mins|minute|minutes)\b"#
        // Search case-insensitively.
        guard let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        // The matched words.
        let phrase = text[range].lowercased()
        // The number in them.
        guard let numberRange = phrase.range(of: #"\d+(?:[.,]\d+)?"#, options: .regularExpression),
            let amount = Double(phrase[numberRange].replacingOccurrences(of: ",", with: "."))
        else { return nil }
        // Hours or minutes.
        let isHours = phrase[numberRange.upperBound...].trimmingCharacters(in: .whitespaces).hasPrefix("h")
        // Remove the phrase.
        text.removeSubrange(range)
        // Seconds.
        return amount * (isHours ? 3_600 : 60)
    }

    /// Removes the first match of a pattern from the text.
    /// - Parameters:
    ///   - pattern: A regular expression.
    ///   - text: The text, changed in place.
    /// - Returns: Whether something was removed.
    @discardableResult
    static func take(_ pattern: String, from text: inout String) -> Bool {
        // Search case-insensitively.
        guard let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return false }
        // Remove it.
        text.removeSubrange(range)
        // Done.
        return true
    }

    /// Tidies what's left of the sentence into a title: no doubled spaces, no dangling "at", "on" or
    /// "from" at the end, no trailing punctuation.
    /// - Parameter text: The leftover text.
    static func cleanTitle(_ text: String) -> String {
        // Collapse runs of spaces.
        var title = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        // Trim the ends.
        title = title.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        // Dangling joining words at the end ("Lunch at", "Dinner on").
        let dangling = #"(\s+(at|on|from|for|by|in|starting))+$"#
        // Remove them.
        title = title.replacingOccurrences(of: dangling, with: "", options: [.regularExpression, .caseInsensitive])
        // And at the start, when the date came first ("at 3pm lunch" leaves "at lunch").
        title = title.replacingOccurrences(
            of: #"^(at|on|from)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
        // Final trim.
        return title.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }
}
