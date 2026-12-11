// AppKit provides NSWorkspace.
import AppKit
// NotchUI provides the island's theme and hex colors.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// Opening things outside the app: meeting links, events in Calendar, Internet Accounts.
@MainActor
enum CalendarActions {
    /// Opens an event's meeting link.
    /// - Parameter event: The event.
    static func join(_ event: CalendarEvent) {
        // Nothing to open without a link.
        guard let link = event.meetingLink else { return }
        // The meeting app or browser takes it from here.
        NSWorkspace.shared.open(link.url)
    }

    /// Shows an event in Calendar, or opens its link for remote events.
    /// - Parameter event: The event.
    static func open(_ event: CalendarEvent) {
        // macOS events open in Calendar by identifier.
        if let identifier = event.systemIdentifier,
            let encoded = identifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
            let url = URL(string: "ical://ekevent/\(encoded)?method=show&options=more")
        {
            // Calendar handles ical:// links.
            NSWorkspace.shared.open(url)
        } else if let url = event.url {
            // The event's own link.
            NSWorkspace.shared.open(url)
        } else {
            // Calendar itself.
            openCalendarApp()
        }
    }

    /// Opens Calendar.
    static func openCalendarApp() {
        // Calendar's bundle ID.
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") else { return }
        // Open it.
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Opens System Settings → Internet Accounts, where Google and Outlook accounts are added (CAL-03).
    static func openInternetAccounts() {
        // The pane's link.
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension") else {
            // Never happens: the link is fixed.
            return
        }
        // Open it.
        NSWorkspace.shared.open(url)
    }
}

/// A calendar's color, from "#RRGGBB", or the theme's accent when unknown.
enum CalendarColor {
    /// Turns a hex string into a color.
    /// - Parameters:
    ///   - hex: The hex string, if any.
    ///   - fallback: The color to use without one.
    static func color(_ hex: String?, fallback: Color) -> Color {
        // Parse, or fall back.
        hex.flatMap { RGBAColor(hex: $0)?.color } ?? fallback
    }
}

/// The small round "Join" button for events with a meeting link (CAL-01).
struct JoinButton: View {
    /// The event.
    let event: CalendarEvent
    /// Whether to show the word beside the icon.
    var showsLabel = true
    /// Runs after joining (to dismiss the island or the alert).
    var onJoin: () -> Void = {}
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The button, when the event has a link.
    var body: some View {
        // Only with a link.
        if let link = event.meetingLink {
            // The button.
            Button {
                // Open the meeting.
                CalendarActions.join(event)
                // Let the caller react.
                onJoin()
            } label: {
                // Icon and word.
                HStack(spacing: 3) {
                    // A camera.
                    Image(systemName: "video.fill")
                    // "Join".
                    if showsLabel { Text("Join", bundle: .module) }
                }
                // Small and bold.
                .font(theme.font(.caption).weight(.semibold))
                // Dark text on the accent.
                .foregroundStyle(.black)
                // Room inside the capsule.
                .padding(.horizontal, showsLabel ? 8 : 6)
                // A little height.
                .padding(.vertical, 3)
                // The accent capsule.
                .background(Capsule().fill(Color.green))
            }
            // No default chrome.
            .buttonStyle(.plain)
            // The service's name on hover.
            .help(Text("Join on \(link.service.displayName)", bundle: .module))
            // Read as one action.
            .accessibilityLabel(Text("Join \(event.title) on \(link.service.displayName)", bundle: .module))
        }
    }
}

/// One event in a list: color bar, time, title, place, Join, and on hover edit and delete.
struct EventRow: View {
    /// The event.
    let event: CalendarEvent
    /// The moment, for "now" highlighting.
    let now: Date
    /// Starts editing, for editable events.
    var onEdit: ((CalendarEvent) -> Void)?
    /// Deletes, for editable events.
    var onDelete: ((CalendarEvent) -> Void)?
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the pointer is over the row.
    @State private var isHovered = false
    /// Whether the delete button asks for a second click.
    @State private var confirmingDelete = false

    /// The row.
    var body: some View {
        // Bar, text, buttons.
        HStack(spacing: 8) {
            // The calendar's color.
            RoundedRectangle(cornerRadius: 1.5)
                // Its color.
                .fill(CalendarColor.color(event.colorHex, fallback: theme.accent))
                // A thin bar.
                .frame(width: 3)
            // Text.
            VStack(alignment: .leading, spacing: 1) {
                // The title.
                Text(event.title)
                    // Body text.
                    .font(theme.font(.body).weight(event.isRunning(at: now) ? .semibold : .regular))
                    // Primary color, struck through when declined.
                    .foregroundStyle(theme.primary)
                    // Declined events are crossed out.
                    .strikethrough(event.isDeclined)
                    // One line.
                    .lineLimit(1)
                // Time and place.
                Text(subtitle)
                    // Small.
                    .font(theme.font(.caption))
                    // Secondary.
                    .foregroundStyle(theme.secondary)
                    // One line.
                    .lineLimit(1)
            }
            // Push the buttons right.
            Spacer(minLength: 4)
            // Edit and delete on hover.
            if isHovered && event.isEditable {
                // Edit.
                if let onEdit {
                    // Pencil.
                    Button {
                        // Start editing.
                        onEdit(event)
                    } label: {
                        // The icon.
                        Image(systemName: "pencil")
                    }
                    // Plain.
                    .buttonStyle(.plain)
                    // Explained.
                    .help(Text("Edit", bundle: .module))
                }
                // Delete, in two clicks.
                if let onDelete {
                    // Trash, then "Delete".
                    Button {
                        // Second click deletes.
                        if confirmingDelete { onDelete(event) } else { confirmingDelete = true }
                    } label: {
                        // The icon, or the word once armed.
                        if confirmingDelete {
                            // Armed.
                            Text("Delete", bundle: .module).foregroundStyle(.red)
                        } else {
                            // Not yet.
                            Image(systemName: "trash")
                        }
                    }
                    // Plain.
                    .buttonStyle(.plain)
                    // Explained.
                    .help(Text("Delete", bundle: .module))
                }
            }
            // Join.
            JoinButton(event: event)
        }
        // Secondary-colored icons.
        .foregroundStyle(theme.secondary)
        // Fixed height for a calm list.
        .frame(height: 30)
        // The whole row is clickable.
        .contentShape(Rectangle())
        // Open in Calendar on click.
        .onTapGesture {
            // Show it.
            CalendarActions.open(event)
        }
        // Track the pointer.
        .onHover { hovering in
            // Remember it.
            isHovered = hovering
            // Leaving disarms the delete button.
            if !hovering { confirmingDelete = false }
        }
        // One element for VoiceOver, with actions.
        .accessibilityElement(children: .combine)
    }

    /// "10:00 – 10:30 · Room 4".
    private var subtitle: String {
        // The time.
        let time = CalendarFormatting.timeRange(of: event)
        // With the place, when given and not just the meeting link.
        if let location = event.location, !location.isEmpty, !location.hasPrefix("http") {
            // Both.
            return "\(time) · \(location)"
        }
        // The time alone.
        return time
    }
}

/// A due reminder in the agenda, with a circle to complete it (CAL-01).
struct ReminderRow: View {
    /// The reminder.
    let reminder: DueReminder
    /// The moment, for "overdue".
    let now: Date
    /// Marks it done.
    let onComplete: (DueReminder) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether it was just ticked, for the check mark before it disappears.
    @State private var isDone = false

    /// The row.
    var body: some View {
        // Circle and text.
        HStack(spacing: 8) {
            // The circle.
            Button {
                // Show the tick.
                isDone = true
                // Mark it done.
                onComplete(reminder)
            } label: {
                // Empty or ticked.
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                    // The list's color.
                    .foregroundStyle(CalendarColor.color(reminder.colorHex, fallback: theme.accent))
            }
            // Plain.
            .buttonStyle(.plain)
            // Explained.
            .accessibilityLabel(Text("Complete \(reminder.title)", bundle: .module))
            // Title.
            Text(reminder.title)
                // Body text.
                .font(theme.font(.body))
                // Primary.
                .foregroundStyle(theme.primary)
                // One line.
                .lineLimit(1)
            // Push the time right.
            Spacer(minLength: 4)
            // Due time, red when overdue.
            if let due = reminder.due {
                // The time, or "Overdue".
                Text(dueText(due))
                    // Small.
                    .font(theme.font(.caption))
                    // Red when late.
                    .foregroundStyle(due < now ? Color.red : theme.secondary)
            }
        }
        // Same height as events.
        .frame(height: 24)
    }

    /// "Overdue", the time, or the list's name.
    /// - Parameter due: When it's due.
    private func dueText(_ due: Date) -> String {
        // Late.
        if due < now && reminder.hasTime { return String(localized: "Overdue", bundle: .module) }
        // The time, when it has one.
        if reminder.hasTime { return due.formatted(date: .omitted, time: .shortened) }
        // The list otherwise.
        return reminder.listTitle
    }
}

/// What the tab shows before Calendar access is granted: why, and a button (CAL-01).
struct CalendarAccessView: View {
    /// The current state.
    let access: CalendarAccess
    /// Asks macOS for access.
    let onRequest: () -> Void
    /// Opens System Settings.
    let onOpenSettings: () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The message and the button.
    var body: some View {
        // Icon, text, button.
        VStack(spacing: 6) {
            // A calendar.
            Image(systemName: "calendar.badge.exclamationmark")
                // Large.
                .font(.system(size: 22))
                // Secondary.
                .foregroundStyle(theme.secondary)
            // Why.
            Text("Calendar needs access to show your events.", bundle: .module)
                // Body.
                .font(theme.font(.body))
                // Primary.
                .foregroundStyle(theme.primary)
                // Centered.
                .multilineTextAlignment(.center)
            // The way forward.
            if access == .denied {
                // Turned off earlier: only System Settings can change it.
                Button(String(localized: "Open System Settings", bundle: .module), action: onOpenSettings)
            } else {
                // Not asked yet: macOS's prompt.
                Button(String(localized: "Allow Access", bundle: .module), action: onRequest)
            }
        }
        // Fill and center.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
