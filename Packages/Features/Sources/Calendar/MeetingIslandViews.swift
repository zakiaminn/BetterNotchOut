// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// A ring that fills as an event runs, with the minutes to go (or left) in the middle (CAL-04).
struct MeetingRing: View {
    /// The event.
    let event: CalendarEvent
    /// The moment.
    let now: Date
    /// The ring's size.
    let size: CGFloat
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The ring.
    var body: some View {
        // Track, fill.
        ZStack {
            // The faint track.
            Circle().stroke(theme.subtle, lineWidth: 2)
            // The elapsed part, from the top, clockwise.
            Circle()
                // Elapsed fraction (empty before the start).
                .trim(from: 0, to: event.progress(at: now))
                // The calendar's color.
                .stroke(
                    CalendarColor.color(event.colorHex, fallback: theme.accent),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round)
                )
                // Start at twelve o'clock.
                .rotationEffect(.degrees(-90))
        }
        // The size.
        .frame(width: size, height: size)
    }
}

/// The left wing while a meeting counts down: the calendar's color and the title.
struct MeetingLeadingWing: View {
    /// The event.
    let event: CalendarEvent
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Dot and title.
    var body: some View {
        // Side by side.
        HStack(spacing: 6) {
            // The calendar's color.
            Circle()
                // Its color.
                .fill(CalendarColor.color(event.colorHex, fallback: theme.accent))
                // Small.
                .frame(width: 7 * theme.layoutScale, height: 7 * theme.layoutScale)
            // The title.
            Text(event.title)
                // Pill text.
                .font(theme.font(.pill))
                // White.
                .foregroundStyle(theme.primary)
                // One line.
                .lineLimit(1)
            // Push left.
            Spacer(minLength: 0)
        }
        // Air from the rounded edge.
        .padding(.leading, 10)
        // Fill the wing.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // One element for VoiceOver.
        .accessibilityElement(children: .ignore)
        // What's coming.
        .accessibilityLabel(Text("Next: \(event.title)", bundle: .module))
    }
}

/// The right wing: the countdown before the start, the ring and minutes left while it runs.
struct MeetingTrailingWing: View {
    /// The event.
    let event: CalendarEvent
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Countdown and ring, redrawn each minute.
    var body: some View {
        // Minute steps are enough: the text shows whole minutes.
        TimelineView(.everyMinute) { timeline in
            // Text, then ring.
            HStack(spacing: 5) {
                // Push right.
                Spacer(minLength: 0)
                // "5m", "Now", "12m".
                Text(CalendarFormatting.shortCountdown(to: event, now: timeline.date))
                    // Pill text, even digits.
                    .font(theme.font(.pill).monospacedDigit())
                    // White before, the accent while running.
                    .foregroundStyle(event.isRunning(at: timeline.date) ? theme.accent : theme.primary)
                // The ring while it runs.
                if event.isRunning(at: timeline.date) {
                    // Small.
                    MeetingRing(event: event, now: timeline.date, size: 13 * theme.layoutScale)
                }
            }
            // Air from the rounded edge.
            .padding(.trailing, 10)
            // Fill the wing.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // One element for VoiceOver.
            .accessibilityElement(children: .ignore)
            // "in 5 min".
            .accessibilityLabel(CalendarFormatting.countdown(to: event, now: timeline.date))
        }
    }
}

/// One wing when another activity shares the island: the ring and the countdown.
struct MeetingMinimal: View {
    /// The event.
    let event: CalendarEvent
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Ring and text.
    var body: some View {
        // Minute steps.
        TimelineView(.everyMinute) { timeline in
            // Side by side.
            HStack(spacing: 4) {
                // The ring.
                MeetingRing(event: event, now: timeline.date, size: 12 * theme.layoutScale)
                // "5m".
                Text(CalendarFormatting.shortCountdown(to: event, now: timeline.date))
                    // Pill text.
                    .font(theme.font(.pill).monospacedDigit())
                    // White.
                    .foregroundStyle(theme.primary)
            }
            // Centered.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // One element for VoiceOver.
            .accessibilityElement(children: .ignore)
            // "Standup, in 5 min".
            .accessibilityLabel("\(event.title), \(CalendarFormatting.countdown(to: event, now: timeline.date))")
        }
    }
}

/// The hover view: title, time, calendar, Join and Dismiss (CAL-04).
struct MeetingExpandedView: View {
    /// The event.
    let event: CalendarEvent
    /// Lets go of the event (after joining, or by hand).
    let onDismiss: () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// One row.
    var body: some View {
        // Minute steps.
        TimelineView(.everyMinute) { timeline in
            // Ring, text, buttons.
            HStack(spacing: 12) {
                // The ring, larger.
                MeetingRing(event: event, now: timeline.date, size: 30 * theme.layoutScale)
                // Title over details.
                VStack(alignment: .leading, spacing: 2) {
                    // The title.
                    Text(event.title)
                        // Body, semibold.
                        .font(theme.font(.body).weight(.semibold))
                        // White.
                        .foregroundStyle(theme.primary)
                        // One line.
                        .lineLimit(1)
                    // "10:00 – 10:30 · in 5 min · Work".
                    Text(
                        [
                            CalendarFormatting.timeRange(of: event),
                            CalendarFormatting.countdown(to: event, now: timeline.date), event.calendarTitle,
                        ]
                        .filter { !$0.isEmpty }.joined(separator: " · ")
                    )
                    // Caption.
                    .font(theme.font(.caption))
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
                    // One line.
                    .lineLimit(1)
                }
                // Push the buttons right.
                Spacer(minLength: 8)
                // Join, which also lets go.
                JoinButton(event: event, onJoin: onDismiss)
                // Dismiss.
                Button(action: onDismiss) {
                    // A cross.
                    Image(systemName: "xmark")
                        // Small and bold.
                        .font(.system(size: 10, weight: .bold))
                        // Dimmed.
                        .foregroundStyle(theme.secondary)
                        // A round hit area.
                        .frame(width: 22, height: 22)
                        // Faint circle.
                        .background(Circle().fill(Color.white.opacity(0.1)))
                }
                // Plain.
                .buttonStyle(.plain)
                // Explained.
                .help(Text("Dismiss", bundle: .module))
            }
            // Room inside the island.
            .padding(.horizontal, 14)
            // Fill.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
