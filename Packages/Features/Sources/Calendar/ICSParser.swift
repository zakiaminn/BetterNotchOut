// Foundation provides Date, Calendar and TimeZone.
import Foundation

/// One content line of an iCalendar file: `NAME;PARAM=value:VALUE` (RFC 5545 §3.1).
struct ICSProperty: Equatable, Sendable {
    /// The property name, uppercased ("DTSTART").
    let name: String
    /// Its parameters by uppercased name, quotes removed ("TZID" → "Europe/Paris").
    let parameters: [String: String]
    /// The raw value after the colon, still escaped.
    let value: String
}

/// How an event repeats: the parts of an RRULE (RFC 5545 §3.3.10) that calendars actually use.
struct RecurrenceRule: Equatable, Sendable {
    /// The basic period.
    enum Frequency: String, Sendable {
        /// Every day.
        case daily = "DAILY"
        /// Every week.
        case weekly = "WEEKLY"
        /// Every month.
        case monthly = "MONTHLY"
        /// Every year.
        case yearly = "YEARLY"
    }

    /// A weekday, optionally with its position in the month ("2TU" is the second Tuesday).
    struct Weekday: Equatable, Sendable {
        /// Calendar weekday: 1 is Sunday … 7 is Saturday.
        let weekday: Int
        /// Which one in the month (1, 2, −1 for the last…), or nil for every one.
        let ordinal: Int?
    }

    /// The basic period.
    var frequency: Frequency
    /// Every how many periods.
    var interval = 1
    /// How many occurrences in all, if limited.
    var count: Int?
    /// The last moment an occurrence may start, if limited.
    var until: Date?
    /// BYDAY: which weekdays.
    var byDay: [Weekday] = []
    /// BYMONTHDAY: which days of the month (negative counts from the end).
    var byMonthDay: [Int] = []
    /// BYMONTH: which months, 1…12.
    var byMonth: [Int] = []

    /// The two-letter weekday codes and their calendar weekday numbers.
    static let weekdayCodes = ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7]

    /// Reads an RRULE value such as `FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE;UNTIL=20270101T000000Z`.
    /// - Parameters:
    ///   - value: The RRULE value.
    ///   - timeZone: The zone for an UNTIL without "Z".
    static func parse(_ value: String, timeZone: TimeZone) -> RecurrenceRule? {
        // The rule's parts as NAME → value.
        var parts: [String: String] = [:]
        // Split "A=1;B=2".
        for pair in value.split(separator: ";") {
            // Split "A=1".
            let pieces = pair.split(separator: "=", maxSplits: 1).map(String.init)
            // Ignore malformed parts.
            guard pieces.count == 2 else { continue }
            // Store it under the uppercased name.
            parts[pieces[0].uppercased()] = pieces[1]
        }
        // FREQ is required and must be one we expand.
        guard let raw = parts["FREQ"], let frequency = Frequency(rawValue: raw.uppercased()) else { return nil }
        // Start the rule.
        var rule = RecurrenceRule(frequency: frequency)
        // INTERVAL, at least 1.
        if let interval = parts["INTERVAL"].flatMap(Int.init) { rule.interval = max(interval, 1) }
        // COUNT.
        rule.count = parts["COUNT"].flatMap(Int.init)
        // UNTIL, a date or a date-time.
        rule.until = parts["UNTIL"].flatMap { ICSParser.date($0, parameters: [:], defaultTimeZone: timeZone)?.date }
        // BYDAY: "MO", "2TU", "-1FR".
        rule.byDay = (parts["BYDAY"] ?? "").split(separator: ",").compactMap { code in
            // The last two letters are the weekday.
            let text = String(code).uppercased()
            // Too short to hold a weekday.
            guard text.count >= 2, let weekday = weekdayCodes[String(text.suffix(2))] else { return nil }
            // Anything before them is the ordinal.
            let prefix = text.dropLast(2)
            // No prefix means every such weekday.
            return Weekday(weekday: weekday, ordinal: prefix.isEmpty ? nil : Int(prefix))
        }
        // BYMONTHDAY.
        rule.byMonthDay = (parts["BYMONTHDAY"] ?? "").split(separator: ",").compactMap { Int($0) }
        // BYMONTH.
        rule.byMonth = (parts["BYMONTH"] ?? "").split(separator: ",").compactMap { Int($0) }
        // Done.
        return rule
    }
}

/// One VEVENT from an iCalendar file.
struct ICSEvent: Equatable, Sendable {
    /// Its UID, shared by a repeating event and its changed occurrences.
    var uid: String
    /// Its title.
    var summary: String
    /// When it (or its first occurrence) starts.
    var start: Date
    /// When it (or its first occurrence) ends.
    var end: Date
    /// Whether it lasts whole days.
    var isAllDay: Bool
    /// The zone its times are written in; nil for floating times and all-day events.
    var timeZone: TimeZone?
    /// Where it is.
    var location: String?
    /// Its notes.
    var notes: String?
    /// Its link.
    var url: URL?
    /// How it repeats, if it does.
    var rule: RecurrenceRule?
    /// Occurrence starts that were deleted (EXDATE).
    var exceptionDates: Set<Date> = []
    /// For a changed occurrence, the original start it replaces (RECURRENCE-ID).
    var recurrenceID: Date?
    /// Whether it was cancelled.
    var isCancelled = false

    /// How long each occurrence lasts.
    var duration: TimeInterval {
        // End minus start, never negative.
        max(end.timeIntervalSince(start), 0)
    }
}

/// A parsed iCalendar file.
struct ICSCalendar: Equatable, Sendable {
    /// The calendar's name (X-WR-CALNAME), if given.
    var name: String?
    /// Its color (X-APPLE-CALENDAR-COLOR or COLOR) as "#RRGGBB", if given.
    var colorHex: String?
    /// Every VEVENT, changed occurrences included.
    var events: [ICSEvent] = []
}

/// One occurrence produced from a calendar file, ready to become a `CalendarEvent`.
struct ICSOccurrence: Equatable, Sendable {
    /// The event it comes from (for a changed occurrence, the changed version).
    let event: ICSEvent
    /// When this occurrence starts.
    let start: Date
    /// When it ends.
    let end: Date
}

/// Reads iCalendar (.ics) text from subscription links and CalDAV servers (CAL-03).
enum ICSParser {
    /// The most occurrences generated per repeating event, so a broken rule can't run forever.
    static let maximumIterations = 20_000

    /// Parses a whole file.
    /// - Parameters:
    ///   - text: The file's text.
    ///   - defaultTimeZone: The zone for floating times and all-day dates (the Mac's).
    static func parse(_ text: String, defaultTimeZone: TimeZone = .current) -> ICSCalendar {
        // The result so far.
        var calendar = ICSCalendar()
        // The properties of the VEVENT being read, if inside one.
        var current: [ICSProperty]?
        // How deep inside nested components (VALARM) within the event we are.
        var nestedDepth = 0
        // Read each unfolded line.
        for line in unfold(text) {
            // Skip lines that aren't properties.
            guard let property = property(from: line) else { continue }
            // Component boundaries.
            if property.name == "BEGIN" {
                // A new event starts.
                if property.value.uppercased() == "VEVENT" && current == nil {
                    // Collect its properties.
                    current = []
                } else if current != nil {
                    // An alarm or other component inside the event.
                    nestedDepth += 1
                }
                // Next line.
                continue
            }
            // Leaving a component.
            if property.name == "END" {
                // Leaving a nested component.
                if nestedDepth > 0 {
                    // One level up.
                    nestedDepth -= 1
                } else if property.value.uppercased() == "VEVENT", let properties = current {
                    // The event is complete: build it.
                    if let event = event(from: properties, defaultTimeZone: defaultTimeZone) {
                        // Keep it.
                        calendar.events.append(event)
                    }
                    // Back outside any event.
                    current = nil
                }
                // Next line.
                continue
            }
            // Inside an event (and not inside an alarm): collect the property.
            if current != nil {
                // Alarms' own properties are ignored.
                if nestedDepth == 0 { current?.append(property) }
            } else if property.name == "X-WR-CALNAME" {
                // The calendar's name.
                calendar.name = unescape(property.value)
            } else if property.name == "X-APPLE-CALENDAR-COLOR" || property.name == "COLOR" {
                // The calendar's color, when it's a hex value.
                calendar.colorHex = normalizedHex(property.value)
            }
        }
        // Done.
        return calendar
    }

    /// Joins folded lines (a line break followed by a space or tab continues the previous line).
    /// - Parameter text: The file's text.
    static func unfold(_ text: String) -> [String] {
        // The finished lines.
        var lines: [String] = []
        // Split on any line ending, keeping empty lines out.
        for raw in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            // A continuation line.
            if let first = raw.first, first == " " || first == "\t", !lines.isEmpty {
                // Append it without its leading space.
                lines[lines.count - 1] += raw.dropFirst()
            } else {
                // A new line.
                lines.append(String(raw))
            }
        }
        // Done.
        return lines
    }

    /// Splits a content line into name, parameters and value.
    /// - Parameter line: An unfolded line.
    static func property(from line: String) -> ICSProperty? {
        // Whether the scan is inside a quoted parameter value.
        var inQuotes = false
        // The index of the colon that ends the name and parameters.
        var colon: String.Index?
        // Scan for the first colon outside quotes.
        for index in line.indices {
            // The character there.
            let character = line[index]
            // Quotes toggle.
            if character == "\"" { inQuotes.toggle() }
            // The first colon outside quotes.
            if character == ":" && !inQuotes {
                // Found it.
                colon = index
                // Stop scanning.
                break
            }
        }
        // Lines without a colon aren't properties.
        guard let colon else { return nil }
        // Name and parameters.
        let head = line[..<colon]
        // The value.
        let value = String(line[line.index(after: colon)...])
        // "NAME;A=1;B=2".
        let pieces = head.split(separator: ";")
        // A property needs a name.
        guard let name = pieces.first, !name.isEmpty else { return nil }
        // The parameters.
        var parameters: [String: String] = [:]
        // Each "A=1".
        for piece in pieces.dropFirst() {
            // Split once at "=".
            let pair = piece.split(separator: "=", maxSplits: 1).map(String.init)
            // Ignore malformed parameters.
            guard pair.count == 2 else { continue }
            // Store without surrounding quotes.
            parameters[pair[0].uppercased()] = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        // Done.
        return ICSProperty(name: name.uppercased(), parameters: parameters, value: value)
    }

    /// Builds an event from its properties.
    /// - Parameters:
    ///   - properties: The VEVENT's properties.
    ///   - defaultTimeZone: The zone for floating times.
    static func event(from properties: [ICSProperty], defaultTimeZone: TimeZone) -> ICSEvent? {
        // The first property with a name.
        func first(_ name: String) -> ICSProperty? {
            // Linear search; events have a few dozen properties.
            properties.first { $0.name == name }
        }
        // An event needs a start.
        guard let startProperty = first("DTSTART"),
            let start = date(
                startProperty.value, parameters: startProperty.parameters, defaultTimeZone: defaultTimeZone)
        else { return nil }
        // The end: DTEND, else DTSTART + DURATION, else one day for dates and zero for times.
        let end: Date
        // An explicit end.
        if let endProperty = first("DTEND"),
            let parsed = date(endProperty.value, parameters: endProperty.parameters, defaultTimeZone: defaultTimeZone)
        {
            // Use it.
            end = parsed.date
        } else if let durationProperty = first("DURATION"), let seconds = duration(durationProperty.value) {
            // Start plus the duration.
            end = start.date.addingTimeInterval(seconds)
        } else {
            // All-day events last a day; timed ones are instants.
            end = start.isDateOnly ? start.date.addingTimeInterval(86_400) : start.date
        }
        // The zone repeats are computed in.
        let zone = start.timeZone ?? defaultTimeZone
        // Build the event.
        var event = ICSEvent(
            uid: first("UID")?.value ?? standInUID(first),
            summary: first("SUMMARY").map { unescape($0.value) } ?? "",
            start: start.date, end: max(end, start.date), isAllDay: start.isDateOnly, timeZone: start.timeZone)
        // Optional text fields.
        event.location = first("LOCATION").map { unescape($0.value) }.flatMap { $0.isEmpty ? nil : $0 }
        // Notes.
        event.notes = first("DESCRIPTION").map { unescape($0.value) }.flatMap { $0.isEmpty ? nil : $0 }
        // The link, when it parses.
        event.url = first("URL").flatMap { URL(string: $0.value.trimmingCharacters(in: .whitespaces)) }
        // The repeat rule.
        event.rule = first("RRULE").flatMap { RecurrenceRule.parse($0.value, timeZone: zone) }
        // Deleted occurrences, possibly several per line and several lines.
        for property in properties where property.name == "EXDATE" {
            // Each comma-separated date.
            for value in property.value.split(separator: ",") {
                // Parsed in the line's own zone.
                if let parsed = date(String(value), parameters: property.parameters, defaultTimeZone: zone) {
                    // Remember it.
                    event.exceptionDates.insert(parsed.date)
                }
            }
        }
        // The occurrence a changed copy replaces.
        if let property = first("RECURRENCE-ID") {
            // Parsed in its own zone.
            event.recurrenceID = date(property.value, parameters: property.parameters, defaultTimeZone: zone)?.date
        }
        // Cancelled events and occurrences.
        event.isCancelled = first("STATUS")?.value.uppercased() == "CANCELLED"
        // Done.
        return event
    }

    /// A UID for an event that comes without one. It's made from what the event says, so it's the same after every
    /// download and every start of the app, and a dismissed event stays dismissed.
    /// - Parameter first: Finds the event's first property with a name.
    private static func standInUID(_ first: (String) -> ICSProperty?) -> String {
        // What makes it this event. Servers write DTSTAMP and the like anew for every download.
        let names = ["DTSTART", "DTEND", "DURATION", "RRULE", "RECURRENCE-ID", "SUMMARY", "LOCATION"]
        // One line each, also for what's missing.
        return Fingerprint.of(names.map { "\($0):\(first($0)?.value ?? "")" }.joined(separator: "\n"))
    }

    /// Reads a DATE or DATE-TIME value.
    /// - Parameters:
    ///   - value: "20261211", "20261211T090000Z" or "20261211T090000".
    ///   - parameters: The property's parameters (TZID, VALUE).
    ///   - defaultTimeZone: The zone for floating times and dates.
    /// - Returns: The moment, whether it was a date only, and the zone it was written in (nil for UTC
    ///   written with "Z" is reported as UTC; nil for floating times and dates).
    static func date(
        _ value: String, parameters: [String: String], defaultTimeZone: TimeZone
    ) -> (date: Date, isDateOnly: Bool, timeZone: TimeZone?)? {
        // Surrounding spaces are tolerated.
        let text = value.trimmingCharacters(in: .whitespaces)
        // The digits of the date part.
        let digits = text.prefix(8)
        // A date needs eight digits.
        guard digits.count == 8, digits.allSatisfy(\.isNumber),
            let year = Int(digits.prefix(4)), let month = Int(digits.dropFirst(4).prefix(2)),
            let day = Int(digits.suffix(2))
        else { return nil }
        // A date-only value: midnight in the default zone, kept on its calendar day.
        if text.count == 8 || parameters["VALUE"]?.uppercased() == "DATE" {
            // A calendar in the default zone.
            var calendar = Calendar(identifier: .gregorian)
            // Use the default zone.
            calendar.timeZone = defaultTimeZone
            // Midnight that day.
            guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
            // A date with no zone of its own.
            return (date, true, nil)
        }
        // "T" then six digits of time.
        let timePart = text.dropFirst(9).prefix(6)
        // The time needs six digits after the "T".
        guard text.dropFirst(8).first == "T", timePart.count == 6, timePart.allSatisfy(\.isNumber),
            let hour = Int(timePart.prefix(2)), let minute = Int(timePart.dropFirst(2).prefix(2)),
            let second = Int(timePart.suffix(2))
        else { return nil }
        // "Z" means UTC; a TZID names the zone; otherwise the time floats in the default zone.
        let zone: TimeZone?
        // UTC.
        if text.hasSuffix("Z") {
            // The UTC zone.
            zone = TimeZone(identifier: "UTC")
        } else if let tzid = parameters["TZID"] {
            // The named zone, or the default when it's unknown.
            zone = timeZone(named: tzid) ?? defaultTimeZone
        } else {
            // Floating.
            zone = nil
        }
        // A calendar in that zone.
        var calendar = Calendar(identifier: .gregorian)
        // The zone, or the default for floating times.
        calendar.timeZone = zone ?? defaultTimeZone
        // The moment.
        guard
            let date = calendar.date(
                from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))
        else { return nil }
        // Done.
        return (date, false, zone)
    }

    /// Reads an ISO 8601 duration such as "PT1H30M", "P1D" or "-PT15M".
    /// - Parameter value: The DURATION value.
    static func duration(_ value: String) -> TimeInterval? {
        // Work on the uppercased text.
        var text = value.uppercased().trimmingCharacters(in: .whitespaces)
        // A leading sign.
        var sign: Double = 1
        // Negative durations.
        if text.hasPrefix("-") {
            // Remember the sign.
            sign = -1
            // Drop it.
            text.removeFirst()
        } else if text.hasPrefix("+") {
            // Drop an explicit plus.
            text.removeFirst()
        }
        // Durations start with "P".
        guard text.hasPrefix("P") else { return nil }
        // Seconds so far.
        var total: Double = 0
        // Digits waiting for their unit.
        var number = ""
        // Whether the time part (after "T") has started.
        var inTime = false
        // Read after the "P".
        for character in text.dropFirst() {
            // Collect digits.
            if character.isNumber {
                // Append the digit.
                number.append(character)
                // Next character.
                continue
            }
            // The amount for this unit.
            let amount = Double(number) ?? 0
            // Start the next number.
            number = ""
            // Apply the unit.
            switch character {
            // The time part starts.
            case "T": inTime = true
            // Weeks.
            case "W": total += amount * 604_800
            // Days.
            case "D": total += amount * 86_400
            // Hours, only in the time part.
            case "H" where inTime: total += amount * 3_600
            // Minutes in the time part ("M" before "T" would be months, which DURATION doesn't allow).
            case "M" where inTime: total += amount * 60
            // Seconds.
            case "S" where inTime: total += amount
            // Anything else is malformed.
            default: return nil
            }
        }
        // Digits without a unit are malformed.
        guard number.isEmpty else { return nil }
        // Apply the sign.
        return sign * total
    }

    /// Undoes iCalendar text escaping: `\n`, `\,`, `\;` and `\\`.
    /// - Parameter text: An escaped TEXT value.
    static func unescape(_ text: String) -> String {
        // The result.
        var result = ""
        // Room for the whole text.
        result.reserveCapacity(text.count)
        // Whether the previous character was a backslash.
        var escaping = false
        // Walk each character.
        for character in text {
            // The character after a backslash.
            if escaping {
                // \n and \N are newlines; anything else stands for itself.
                result.append(character == "n" || character == "N" ? "\n" : character)
                // The escape is done.
                escaping = false
            } else if character == "\\" {
                // Start an escape.
                escaping = true
            } else {
                // An ordinary character.
                result.append(character)
            }
        }
        // Done.
        return result
    }

    /// A time zone from a TZID: an IANA name, a prefixed IANA name ("/mozilla.org/…/Europe/Paris") or
    /// a Windows name ("W. Europe Standard Time") as Outlook writes them.
    /// - Parameter name: The TZID.
    static func timeZone(named name: String) -> TimeZone? {
        // An IANA name as is.
        if let zone = TimeZone(identifier: name) { return zone }
        // A Windows name.
        if let iana = windowsZones[name], let zone = TimeZone(identifier: iana) { return zone }
        // The path's last two or three components ("Europe/Paris", "America/Indiana/Knox").
        let components = name.split(separator: "/")
        // Try the longest tail first.
        for length in [3, 2] where components.count >= length {
            // Join the tail.
            let tail = components.suffix(length).joined(separator: "/")
            // A real zone.
            if let zone = TimeZone(identifier: tail) { return zone }
        }
        // Unknown.
        return nil
    }

    /// The Windows time zone names Outlook and Exchange write, mapped to IANA zones (the common ones).
    static let windowsZones: [String: String] = [
        "Dateline Standard Time": "Etc/GMT+12", "Hawaiian Standard Time": "Pacific/Honolulu",
        "Alaskan Standard Time": "America/Anchorage", "Pacific Standard Time": "America/Los_Angeles",
        "US Mountain Standard Time": "America/Phoenix", "Mountain Standard Time": "America/Denver",
        "Central Standard Time": "America/Chicago", "Central America Standard Time": "America/Guatemala",
        "Mexico Standard Time": "America/Mexico_City", "Eastern Standard Time": "America/New_York",
        "Canada Central Standard Time": "America/Regina", "SA Pacific Standard Time": "America/Bogota",
        "Atlantic Standard Time": "America/Halifax", "Newfoundland Standard Time": "America/St_Johns",
        "E. South America Standard Time": "America/Sao_Paulo", "Argentina Standard Time": "America/Buenos_Aires",
        "UTC": "UTC", "GMT Standard Time": "Europe/London", "Greenwich Standard Time": "Atlantic/Reykjavik",
        "W. Europe Standard Time": "Europe/Berlin", "Central Europe Standard Time": "Europe/Budapest",
        "Romance Standard Time": "Europe/Paris", "Central European Standard Time": "Europe/Warsaw",
        "W. Central Africa Standard Time": "Africa/Lagos", "GTB Standard Time": "Europe/Bucharest",
        "E. Europe Standard Time": "Europe/Chisinau", "Egypt Standard Time": "Africa/Cairo",
        "South Africa Standard Time": "Africa/Johannesburg", "FLE Standard Time": "Europe/Kiev",
        "Israel Standard Time": "Asia/Jerusalem", "Turkey Standard Time": "Europe/Istanbul",
        "Arab Standard Time": "Asia/Riyadh", "Russian Standard Time": "Europe/Moscow",
        "Arabian Standard Time": "Asia/Dubai", "Iran Standard Time": "Asia/Tehran",
        "Pakistan Standard Time": "Asia/Karachi", "India Standard Time": "Asia/Kolkata",
        "Nepal Standard Time": "Asia/Kathmandu", "Bangladesh Standard Time": "Asia/Dhaka",
        "SE Asia Standard Time": "Asia/Bangkok", "China Standard Time": "Asia/Shanghai",
        "Singapore Standard Time": "Asia/Singapore", "Taipei Standard Time": "Asia/Taipei",
        "W. Australia Standard Time": "Australia/Perth", "Tokyo Standard Time": "Asia/Tokyo",
        "Korea Standard Time": "Asia/Seoul", "Cen. Australia Standard Time": "Australia/Adelaide",
        "AUS Eastern Standard Time": "Australia/Sydney", "E. Australia Standard Time": "Australia/Brisbane",
        "New Zealand Standard Time": "Pacific/Auckland",
    ]

    /// "#RRGGBB" from a color value such as "#FF2968FF" or "#ff2968"; nil for names like "red".
    /// - Parameter value: The color value.
    static func normalizedHex(_ value: String) -> String? {
        // Drop spaces and the hash.
        let digits = value.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        // Six or eight hex digits.
        guard digits.count == 6 || digits.count == 8, digits.allSatisfy(\.isHexDigit) else { return nil }
        // Keep the color, drop any alpha.
        return "#" + digits.prefix(6).uppercased()
    }
}

extension ICSCalendar {
    /// Every occurrence that overlaps an interval: repeats expanded, deleted occurrences dropped,
    /// changed occurrences swapped in, cancelled ones removed. Sorted by start.
    /// - Parameters:
    ///   - interval: The window to fill.
    ///   - defaultTimeZone: The zone for floating times and all-day events.
    func occurrences(overlapping interval: DateInterval, defaultTimeZone: TimeZone = .current) -> [ICSOccurrence] {
        // Changed occurrences by UID, then by the start they replace.
        var overrides: [String: [Date: ICSEvent]] = [:]
        // Collect them.
        for event in events {
            // Only events with a RECURRENCE-ID are changes.
            guard let recurrenceID = event.recurrenceID else { continue }
            // File it under its UID.
            overrides[event.uid, default: [:]][recurrenceID] = event
        }
        // The result.
        var result: [ICSOccurrence] = []
        // Expand each master event.
        for event in events where event.recurrenceID == nil && !event.isCancelled {
            // This event's changes.
            let changes = overrides[event.uid] ?? [:]
            // Each original occurrence start.
            for start in event.occurrenceStarts(through: interval.end, defaultTimeZone: defaultTimeZone) {
                // Deleted occurrences are skipped.
                if event.exceptionDates.contains(start) { continue }
                // A changed occurrence is handled below.
                if changes[start] != nil { continue }
                // Its end.
                let end = start.addingTimeInterval(event.duration)
                // Keep it when it overlaps the window (zero-length events count at their start).
                if Self.overlaps(start: start, end: end, interval: interval) {
                    // Add it.
                    result.append(ICSOccurrence(event: event, start: start, end: end))
                }
            }
            // Changed occurrences, wherever they moved to.
            for change in changes.values where !change.isCancelled {
                // Keep it when it overlaps the window.
                if Self.overlaps(start: change.start, end: change.end, interval: interval) {
                    // Add it.
                    result.append(ICSOccurrence(event: change, start: change.start, end: change.end))
                }
            }
        }
        // Earliest first.
        return result.sorted { ($0.start, $0.event.summary) < ($1.start, $1.event.summary) }
    }

    /// Whether an occurrence overlaps a window.
    /// - Parameters:
    ///   - start: Its start.
    ///   - end: Its end.
    ///   - interval: The window.
    static func overlaps(start: Date, end: Date, interval: DateInterval) -> Bool {
        // Instants count when they fall inside; spans when they cross the window.
        end > start ? (start < interval.end && end > interval.start) : interval.contains(start)
    }
}

extension ICSEvent {
    /// Every original occurrence start from the first one up to a limit, following the repeat rule
    /// in the event's own time zone (so a 9:00 meeting stays at 9:00 across daylight saving).
    /// - Parameters:
    ///   - limit: Stop after this moment.
    ///   - defaultTimeZone: The zone for floating times and all-day events.
    func occurrenceStarts(through limit: Date, defaultTimeZone: TimeZone) -> [Date] {
        // A one-off event has just its start.
        guard let rule else { return start <= limit ? [start] : [] }
        // A Gregorian calendar in the event's zone.
        var calendar = Calendar(identifier: .gregorian)
        // Floating and all-day events use the Mac's zone.
        calendar.timeZone = timeZone ?? defaultTimeZone
        // Weeks start on Monday, the iCalendar default.
        calendar.firstWeekday = 2
        // The first occurrence's date and time parts.
        let base = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: start)
        // Results.
        var starts: [Date] = []
        // Occurrences counted toward COUNT.
        var counted = 0
        // Walk period by period.
        for period in 0..<ICSParser.maximumIterations {
            // The first moment of this period.
            guard let periodStart = periodStart(period, rule: rule, calendar: calendar) else { break }
            // Past the limit and past the rule's end: nothing more can come.
            if periodStart > limit.addingTimeInterval(32 * 86_400) { break }
            // This period's candidate starts, in order.
            let candidates = candidates(in: periodStart, rule: rule, calendar: calendar, base: base)
            // Check each.
            for candidate in candidates where candidate >= start {
                // Past UNTIL ends the rule.
                if let until = rule.until, candidate > until { return starts }
                // Past COUNT ends the rule.
                if let count = rule.count, counted >= count { return starts }
                // It counts.
                counted += 1
                // Past the caller's limit: done.
                if candidate > limit { return starts }
                // Keep it.
                starts.append(candidate)
            }
        }
        // The iteration cap was reached.
        return starts
    }

    /// The first moment of the nth period after the first occurrence's period.
    /// - Parameters:
    ///   - index: Which period, from 0.
    ///   - rule: The repeat rule.
    ///   - calendar: A calendar in the event's zone.
    private func periodStart(_ index: Int, rule: RecurrenceRule, calendar: Calendar) -> Date? {
        // How many basic units to step.
        let steps = index * rule.interval
        // Step from the first occurrence's own period.
        switch rule.frequency {
        // Days.
        case .daily: return calendar.date(byAdding: .day, value: steps, to: calendar.startOfDay(for: start))
        // Weeks, from the Monday of the first occurrence's week.
        case .weekly:
            // That week's start.
            guard let week = calendar.dateInterval(of: .weekOfYear, for: start)?.start else { return nil }
            // Step whole weeks.
            return calendar.date(byAdding: .weekOfYear, value: steps, to: week)
        // Months, from the first of the first occurrence's month.
        case .monthly:
            // That month's start.
            guard let month = calendar.dateInterval(of: .month, for: start)?.start else { return nil }
            // Step whole months.
            return calendar.date(byAdding: .month, value: steps, to: month)
        // Years, from the first of the first occurrence's year.
        case .yearly:
            // That year's start.
            guard let year = calendar.dateInterval(of: .year, for: start)?.start else { return nil }
            // Step whole years.
            return calendar.date(byAdding: .year, value: steps, to: year)
        }
    }

    /// The occurrence starts inside one period, sorted.
    /// - Parameters:
    ///   - periodStart: The period's first moment.
    ///   - rule: The repeat rule.
    ///   - calendar: A calendar in the event's zone.
    ///   - base: The first occurrence's date and time parts.
    private func candidates(
        in periodStart: Date, rule: RecurrenceRule, calendar: Calendar, base: DateComponents
    ) -> [Date] {
        // The period's year, month and day.
        let parts = calendar.dateComponents([.year, .month, .day], from: periodStart)
        // A date in the period at the first occurrence's time of day.
        func at(year: Int?, month: Int?, day: Int?) -> Date? {
            // Build it from parts so daylight saving keeps the wall-clock time.
            calendar.date(
                from: DateComponents(
                    year: year, month: month, day: day, hour: base.hour, minute: base.minute, second: base.second))
        }
        // The days that make up the period, as dates at the occurrence's time.
        var dates: [Date] = []
        // Fill per frequency.
        switch rule.frequency {
        // One day per period.
        case .daily:
            // That day.
            if let date = at(year: parts.year, month: parts.month, day: parts.day) { dates = [date] }
        // A week: the listed weekdays, or the first occurrence's weekday.
        case .weekly:
            // The weekdays to use.
            let weekdays = rule.byDay.isEmpty ? [base.weekday ?? 2] : rule.byDay.map(\.weekday)
            // Each weekday in this Monday-first week.
            dates = weekdays.compactMap { weekday in
                // Days after Monday: Monday 0 … Sunday 6.
                let offset = (weekday + 5) % 7
                // That day.
                guard let day = calendar.date(byAdding: .day, value: offset, to: periodStart) else { return nil }
                // Its parts.
                let dayParts = calendar.dateComponents([.year, .month, .day], from: day)
                // At the occurrence's time.
                return at(year: dayParts.year, month: dayParts.month, day: dayParts.day)
            }
        // A month: listed days, listed weekdays, or the first occurrence's day number.
        case .monthly:
            // Delegate to the month helper.
            dates = monthDates(
                year: parts.year, month: parts.month, rule: rule, calendar: calendar, base: base, at: at)
        // A year: each listed month (or the first occurrence's month), like a monthly rule.
        case .yearly:
            // Months to visit.
            let months = rule.byMonth.isEmpty ? [base.month ?? 1] : rule.byMonth
            // Each month's dates.
            for month in months {
                // A yearly rule without day lists repeats the first occurrence's day.
                dates += monthDates(
                    year: parts.year, month: month, rule: rule, calendar: calendar, base: base, at: at)
            }
        }
        // BYMONTH also limits daily and weekly rules.
        if !rule.byMonth.isEmpty && (rule.frequency == .daily || rule.frequency == .weekly) {
            // Keep dates in listed months.
            dates = dates.filter { rule.byMonth.contains(calendar.component(.month, from: $0)) }
        }
        // BYDAY also limits daily rules.
        if !rule.byDay.isEmpty && rule.frequency == .daily {
            // Keep listed weekdays.
            dates = dates.filter { date in
                rule.byDay.contains { $0.weekday == calendar.component(.weekday, from: date) }
            }
        }
        // In order, without duplicates.
        return Array(Set(dates)).sorted()
    }

    /// The dates in one month that a monthly (or yearly) rule selects.
    /// - Parameters:
    ///   - year: The year.
    ///   - month: The month.
    ///   - rule: The repeat rule.
    ///   - calendar: A calendar in the event's zone.
    ///   - base: The first occurrence's date and time parts.
    ///   - at: Builds a date at the occurrence's time of day.
    private func monthDates(
        year: Int?, month: Int?, rule: RecurrenceRule, calendar: Calendar, base: DateComponents,
        at: (Int?, Int?, Int?) -> Date?
    ) -> [Date] {
        // The month's first day.
        guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
            let length = calendar.range(of: .day, in: .month, for: first)?.count
        else { return [] }
        // Listed days of the month (negative from the end).
        if !rule.byMonthDay.isEmpty {
            // Each listed day that exists this month.
            return rule.byMonthDay.compactMap { day in
                // Negative days count back from the last.
                let actual = day > 0 ? day : length + day + 1
                // Skip days the month doesn't have.
                guard (1...length).contains(actual) else { return nil }
                // At the occurrence's time.
                return at(year, month, actual)
            }
        }
        // Listed weekdays, optionally the nth one.
        if !rule.byDay.isEmpty {
            // Results.
            var dates: [Date] = []
            // The weekday of the 1st.
            let firstWeekday = calendar.component(.weekday, from: first)
            // Each listed weekday.
            for entry in rule.byDay {
                // Every day of the month with that weekday.
                let days = (1...length).filter { day in (firstWeekday + day - 2) % 7 + 1 == entry.weekday }
                // The nth one, the nth from the end, or all of them.
                let chosen: [Int]
                // Pick by ordinal.
                if let ordinal = entry.ordinal {
                    // Positive from the start, negative from the end.
                    let index = ordinal > 0 ? ordinal - 1 : days.count + ordinal
                    // Skip ordinals the month doesn't have (a fifth Monday).
                    chosen = days.indices.contains(index) ? [days[index]] : []
                } else {
                    // Every one.
                    chosen = days
                }
                // At the occurrence's time.
                dates += chosen.compactMap { at(year, month, $0) }
            }
            // Done.
            return dates
        }
        // The first occurrence's day number, skipped in months too short for it (RFC 5545).
        guard let day = base.day, day <= length else { return [] }
        // At the occurrence's time.
        return at(year, month, day).map { [$0] } ?? []
    }
}
