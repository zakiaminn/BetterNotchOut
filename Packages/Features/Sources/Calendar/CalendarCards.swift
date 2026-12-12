// NotchKit provides the Home card span.
import NotchKit
// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The days a month grid shows: whole weeks from the one holding the 1st to the one holding the last day.
enum MonthGrid {
    /// The grid's days; days outside the month are included to fill the weeks.
    /// - Parameters:
    ///   - month: Any day in the month.
    ///   - calendar: The calendar, for the first weekday.
    static func days(of month: Date, calendar: Calendar) -> [Date] {
        // The month's bounds.
        guard let interval = calendar.dateInterval(of: .month, for: month),
            // The week holding the 1st.
            let firstWeek = calendar.dateInterval(of: .weekOfMonth, for: interval.start),
            // The week holding the last day.
            let lastWeek = calendar.dateInterval(of: .weekOfMonth, for: interval.end.addingTimeInterval(-1))
        else { return [] }
        // Every day from the first week's start to the last week's end.
        var days: [Date] = []
        // From the first week's start.
        var day = firstWeek.start
        // Until the last week ends (six weeks at most).
        while day < lastWeek.end && days.count < 42 {
            // Add it.
            days.append(day)
            // The next day; the fallback ends the loop.
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? lastWeek.end
        }
        // Done.
        return days
    }

    /// The weekday letters in the calendar's order ("M T W T F S S" where weeks start on Monday).
    /// - Parameter calendar: The calendar.
    static func weekdaySymbols(_ calendar: Calendar) -> [String] {
        // The very short symbols, Sunday first.
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        // Rotate to the first weekday.
        let first = calendar.firstWeekday - 1
        // Rotated.
        return Array(symbols[first...] + symbols[..<first])
    }
}

/// A small month calendar with today circled and dots on days with events (CAL-06, HOME-02).
struct MonthGridView: View {
    /// What to show.
    let model: CalendarModel
    /// Whether to show the month's name and arrows.
    var showsHeader = true
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Months away from this one.
    @State private var offset = 0

    /// The grid.
    var body: some View {
        // The month shown.
        let calendar = model.calendar
        // Today.
        let today = model.now()
        // The month, moved by the arrows.
        let month = calendar.date(byAdding: .month, value: offset, to: today) ?? today
        // Header, weekdays, days.
        VStack(spacing: 3) {
            // The month's name and arrows.
            if showsHeader {
                // One row.
                HStack {
                    // "December 2026".
                    Text(month.formatted(.dateTime.month(.wide).year()))
                        // Caption, semibold.
                        .font(theme.font(.caption).weight(.semibold))
                        // Primary.
                        .foregroundStyle(theme.primary)
                    // Push the arrows right.
                    Spacer()
                    // Back a month.
                    Button {
                        // Back.
                        offset -= 1
                    } label: {
                        // Arrow.
                        Image(systemName: "chevron.left")
                    }
                    // Explained.
                    .accessibilityLabel(Text("Previous Month", bundle: .module))
                    // Back to today.
                    if offset != 0 {
                        // Today.
                        Button(String(localized: "Today", bundle: .module)) { offset = 0 }
                    }
                    // On a month.
                    Button {
                        // On.
                        offset += 1
                    } label: {
                        // Arrow.
                        Image(systemName: "chevron.right")
                    }
                    // Explained.
                    .accessibilityLabel(Text("Next Month", bundle: .module))
                }
                // Plain small buttons.
                .buttonStyle(.plain)
                // Small.
                .font(theme.font(.caption))
                // Secondary.
                .foregroundStyle(theme.secondary)
            }
            // The weekdays and days.
            let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
            // The grid.
            LazyVGrid(columns: columns, spacing: 2) {
                // Weekday letters.
                ForEach(Array(MonthGrid.weekdaySymbols(calendar).enumerated()), id: \.offset) { _, symbol in
                    // The letter.
                    Text(symbol).font(theme.font(.caption)).foregroundStyle(theme.subtle)
                }
                // Each day.
                ForEach(MonthGrid.days(of: month, calendar: calendar), id: \.self) { day in
                    // The cell.
                    dayCell(
                        day, inMonth: calendar.isDate(day, equalTo: month, toGranularity: .month),
                        isToday: calendar.isDate(day, inSameDayAs: today))
                }
            }
        }
    }

    /// One day's number, circled when today, with a dot when it has events.
    /// - Parameters:
    ///   - day: The day.
    ///   - inMonth: Whether it belongs to the month shown.
    ///   - isToday: Whether it's today.
    private func dayCell(_ day: Date, inMonth: Bool, isToday: Bool) -> some View {
        // Number over dot.
        VStack(spacing: 1) {
            // The number.
            Text(day.formatted(.dateTime.day()))
                // Caption, even digits.
                .font(theme.font(.caption).monospacedDigit().weight(isToday ? .bold : .regular))
                // Dark on the accent for today, faint outside the month.
                .foregroundStyle(isToday ? Color.black : inMonth ? theme.primary : theme.subtle)
                // A round cell.
                .frame(width: 18, height: 18)
                // The accent circle for today.
                .background(Circle().fill(isToday ? theme.accent : Color.clear))
            // A dot for days with events.
            Circle()
                // Shown only with events.
                .fill(model.hasEvents(on: day) && inMonth ? theme.secondary : Color.clear)
                // Tiny.
                .frame(width: 3, height: 3)
        }
        // One element for VoiceOver.
        .accessibilityElement(children: .ignore)
        // The date.
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
    }
}

/// The Up Next card: the next events with countdowns and Join buttons (HOME-02).
struct UpNextCard: View {
    /// What to show.
    let model: CalendarModel
    /// The card's size.
    let span: HomeCardSpan
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The events, or a calm empty state.
    var body: some View {
        // Redrawn each minute for the countdowns.
        TimelineView(.everyMinute) { timeline in
            // More rows in taller cards.
            let events = model.upNext(limit: max(span.rows * 2 - 1, 1))
            // Heading and rows.
            VStack(alignment: .leading, spacing: 4) {
                // The heading.
                Label {
                    // "Up Next".
                    Text("Up Next", bundle: .module)
                } icon: {
                    // A calendar.
                    Image(systemName: "calendar")
                }
                // Small.
                .font(theme.font(.caption).weight(.semibold))
                // Secondary.
                .foregroundStyle(theme.secondary)
                // The events.
                if events.isEmpty {
                    // Nothing coming.
                    Text(
                        model.access == .granted || model.hasRemoteSources
                            ? String(localized: "Nothing coming up.", bundle: .module)
                            : String(localized: "Allow Calendar access in the Calendar tab.", bundle: .module)
                    )
                    // Caption, so the hint fits a wide card.
                    .font(theme.font(.caption))
                    // Faint.
                    .foregroundStyle(theme.subtle)
                    // Wraps onto a second line rather than cutting off.
                    .lineLimit(2)
                    // Grows downward instead of truncating.
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    // Each event.
                    ForEach(events) { event in
                        // One compact row.
                        upNextRow(event, now: timeline.date)
                    }
                }
                // Push up.
                Spacer(minLength: 0)
            }
        }
    }

    /// Color bar, title, countdown, Join.
    /// - Parameters:
    ///   - event: The event.
    ///   - now: The moment.
    private func upNextRow(_ event: CalendarEvent, now: Date) -> some View {
        // One row.
        HStack(spacing: 6) {
            // The calendar's color.
            RoundedRectangle(cornerRadius: 1.5)
                // Its color.
                .fill(CalendarColor.color(event.colorHex, fallback: theme.accent))
                // A thin bar.
                .frame(width: 3, height: 26)
            // Title over countdown.
            VStack(alignment: .leading, spacing: 0) {
                // The title.
                Text(event.title)
                    // Body.
                    .font(theme.font(.body))
                    // Primary.
                    .foregroundStyle(theme.primary)
                    // One line.
                    .lineLimit(1)
                // "10:00 · in 5 min" today, "Monday · 10:00" on a later day.
                Text(CalendarFormatting.upNextLine(for: event, now: now, calendar: model.calendar))
                    // Small.
                    .font(theme.font(.caption))
                    // Secondary.
                    .foregroundStyle(theme.secondary)
                    // One line.
                    .lineLimit(1)
            }
            // Push Join right.
            Spacer(minLength: 4)
            // Join, icon only in narrow cards.
            JoinButton(event: event, showsLabel: span.columns > 1)
        }
        // The whole row opens the event.
        .contentShape(Rectangle())
        // Open it.
        .onTapGesture {
            // In Calendar.
            CalendarActions.open(event)
        }
    }
}
