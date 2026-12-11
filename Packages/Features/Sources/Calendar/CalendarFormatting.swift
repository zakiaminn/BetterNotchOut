// Foundation provides date formatting.
import Foundation

/// Text for times and countdowns, shared by the tab, the island, the alert and the menu bar.
enum CalendarFormatting {
    /// Whole minutes from one moment to another, rounded up so "starts in 1 min" shows until the start.
    /// - Parameters:
    ///   - from: The earlier moment.
    ///   - to: The later moment.
    static func minutes(from: Date, to: Date) -> Int {
        // Rounded up, never negative.
        max(Int((to.timeIntervalSince(from) / 60).rounded(.up)), 0)
    }

    /// A length of time in minutes as "5 min" or "1 hr, 5 min" (abbreviated: "5m", "1h 5m").
    /// - Parameters:
    ///   - minutes: The length.
    ///   - abbreviated: Whether to use the narrow units.
    static func duration(minutes: Int, abbreviated: Bool = false) -> String {
        // A formatter for hours and minutes.
        let formatter = DateComponentsFormatter()
        // Hours and minutes only.
        formatter.allowedUnits = minutes >= 60 ? [.hour, .minute] : [.minute]
        // "5m" or "5 min".
        formatter.unitsStyle = abbreviated ? .abbreviated : .short
        // Leave out "0 min" in "1 hr".
        formatter.zeroFormattingBehavior = .dropAll
        // Format it; the fallback never shows in practice.
        return formatter.string(from: TimeInterval(max(minutes, 1) * 60)) ?? "\(minutes)"
    }

    /// The countdown for an event: "in 5 min", "12 min left" or "Ended".
    /// - Parameters:
    ///   - event: The event.
    ///   - now: The moment.
    static func countdown(to event: CalendarEvent, now: Date) -> String {
        // Before the start.
        if now < event.start {
            // Minutes to go.
            let left = duration(minutes: minutes(from: now, to: event.start))
            // "in 5 min".
            return String(localized: "in \(left)", bundle: .module)
        }
        // While it runs.
        if now < event.end {
            // Minutes left.
            let left = duration(minutes: minutes(from: now, to: event.end))
            // "12 min left".
            return String(localized: "\(left) left", bundle: .module)
        }
        // Over.
        return String(localized: "Ended", bundle: .module)
    }

    /// The island's short countdown: "5m" before the start, "12m" left while it runs, "Now" in the
    /// first minute.
    /// - Parameters:
    ///   - event: The event.
    ///   - now: The moment.
    static func shortCountdown(to event: CalendarEvent, now: Date) -> String {
        // Before the start.
        if now < event.start {
            // "5m".
            return duration(minutes: minutes(from: now, to: event.start), abbreviated: true)
        }
        // Over.
        guard now < event.end else { return String(localized: "Ended", bundle: .module) }
        // The first minute.
        if now.timeIntervalSince(event.start) < 60 { return String(localized: "Now", bundle: .module) }
        // "12m".
        return duration(minutes: minutes(from: now, to: event.end), abbreviated: true)
    }

    /// An event's time: "All day", or "10:00 – 10:30" in the user's clock style.
    /// - Parameter event: The event.
    static func timeRange(of event: CalendarEvent) -> String {
        // All-day events have no times.
        guard !event.isAllDay else { return String(localized: "All day", bundle: .module) }
        // The start to the end, times only.
        return (event.start..<max(event.end, event.start)).formatted(date: .omitted, time: .shortened)
    }

    /// An event's start time alone: "10:00".
    /// - Parameter event: The event.
    static func startTime(of event: CalendarEvent) -> String {
        // All-day events have no time.
        guard !event.isAllDay else { return String(localized: "All day", bundle: .module) }
        // The time only.
        return event.start.formatted(date: .omitted, time: .shortened)
    }

    /// A day's heading: "Today", "Tomorrow", or "Saturday 12 December".
    /// - Parameters:
    ///   - day: The day.
    ///   - calendar: The calendar for "today".
    ///   - now: The moment.
    static func dayTitle(_ day: Date, calendar: Calendar, now: Date) -> String {
        // Today.
        if calendar.isDate(day, inSameDayAs: now) { return String(localized: "Today", bundle: .module) }
        // Tomorrow.
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(day, inSameDayAs: tomorrow)
        {
            // Tomorrow.
            return String(localized: "Tomorrow", bundle: .module)
        }
        // The weekday, day and month.
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}
