// Foundation provides Date and URL.
import Foundation

/// Where an event came from (CAL-03).
enum CalendarSourceKind: String, Codable, Sendable {
    /// A calendar in macOS's Calendar database: iCloud, Google, Outlook/Exchange and other accounts
    /// added in System Settings → Internet Accounts, and local calendars.
    case system
    /// A read-only .ics subscription link.
    case ics
    /// A CalDAV account added in BetterNotchOut.
    case caldav
}

/// A calendar the user can show or hide.
struct CalendarInfo: Identifiable, Hashable, Sendable {
    /// Stable key: EventKit's calendar identifier, or the subscription's or account's calendar key.
    let id: String
    /// The calendar's name.
    let title: String
    /// The account or link it belongs to ("iCloud", "Google", a subscription's name).
    let accountTitle: String
    /// Its color as "#RRGGBB", if known.
    let colorHex: String?
    /// Where it comes from.
    let source: CalendarSourceKind
    /// Whether new events can be added to it (system calendars that allow it).
    let allowsNewEvents: Bool
}

/// The service a meeting link belongs to, for the Join button's icon and name.
enum MeetingService: String, Codable, Sendable, CaseIterable {
    /// Zoom.
    case zoom
    /// Google Meet.
    case meet
    /// Microsoft Teams.
    case teams
    /// Webex.
    case webex
    /// GoTo Meeting.
    case goTo
    /// Amazon Chime.
    case chime
    /// Whereby.
    case whereby
    /// FaceTime links.
    case faceTime
    /// Slack huddles.
    case slack
    /// Jitsi Meet.
    case jitsi
    /// Skype.
    case skype
    /// BlueJeans.
    case blueJeans
    /// RingCentral.
    case ringCentral
    /// Around.
    case around

    /// The service's name on the Join button's tooltip.
    var displayName: String {
        // Product names aren't translated.
        switch self {
        // Zoom.
        case .zoom: "Zoom"
        // Google Meet.
        case .meet: "Google Meet"
        // Teams.
        case .teams: "Microsoft Teams"
        // Webex.
        case .webex: "Webex"
        // GoTo.
        case .goTo: "GoTo Meeting"
        // Chime.
        case .chime: "Amazon Chime"
        // Whereby.
        case .whereby: "Whereby"
        // FaceTime.
        case .faceTime: "FaceTime"
        // Slack.
        case .slack: "Slack"
        // Jitsi.
        case .jitsi: "Jitsi Meet"
        // Skype.
        case .skype: "Skype"
        // BlueJeans.
        case .blueJeans: "BlueJeans"
        // RingCentral.
        case .ringCentral: "RingCentral"
        // Around.
        case .around: "Around"
        }
    }
}

/// A link to join an online meeting.
struct MeetingLink: Hashable, Sendable, Codable {
    /// Which service it's for.
    let service: MeetingService
    /// The link to open.
    let url: URL
}

/// One event occurrence, from any source, ready to show.
struct CalendarEvent: Identifiable, Hashable, Sendable {
    /// Unique across sources and occurrences: the source, its event key and the occurrence's start.
    let id: String
    /// The event's title.
    var title: String
    /// When it starts.
    var start: Date
    /// When it ends.
    var end: Date
    /// Whether it lasts whole days.
    var isAllDay: Bool
    /// Where it is, if given.
    var location: String?
    /// Its notes, if given.
    var notes: String?
    /// Its link, if given.
    var url: URL?
    /// The calendar it's in.
    var calendarID: String
    /// That calendar's name.
    var calendarTitle: String
    /// That calendar's color as "#RRGGBB", if known.
    var colorHex: String?
    /// Where it came from.
    var source: CalendarSourceKind
    /// EventKit's identifier, for system events that can be opened, edited or deleted.
    var systemIdentifier: String?
    /// Whether the user may edit or delete it from the notch: a one-off event in a writable system
    /// calendar (CAL-02).
    var isEditable: Bool
    /// Whether the user declined it; declined events never count down or alert.
    var isDeclined: Bool
    /// The meeting link found in its URL, location or notes, if any.
    var meetingLink: MeetingLink?

    /// Whether it is happening at a moment.
    /// - Parameter date: The moment.
    func isRunning(at date: Date) -> Bool {
        // Started and not yet over.
        start <= date && date < end
    }

    /// How far through the event a moment is, 0…1.
    /// - Parameter date: The moment.
    func progress(at date: Date) -> Double {
        // A zero-length event is either not started or done.
        let length = end.timeIntervalSince(start)
        // Avoid dividing by zero.
        guard length > 0 else { return date >= start ? 1 : 0 }
        // Elapsed over length, kept within 0…1.
        return min(max(date.timeIntervalSince(start) / length, 0), 1)
    }
}

/// A reminder that is due, shown inline in the agenda (CAL-01).
struct DueReminder: Identifiable, Hashable, Sendable {
    /// EventKit's identifier.
    let id: String
    /// The reminder's title.
    let title: String
    /// When it's due, if it has a date.
    let due: Date?
    /// Whether the due date has a time (rather than just a day).
    let hasTime: Bool
    /// The list it's in.
    let listTitle: String
    /// The list's color as "#RRGGBB", if known.
    let colorHex: String?
}

/// A new or changed one-off event, as the editor hands it to the store (CAL-02).
struct EventDraft: Equatable, Sendable {
    /// EventKit's identifier when editing, nil when adding.
    var systemIdentifier: String?
    /// The title.
    var title: String
    /// When it starts.
    var start: Date
    /// When it ends.
    var end: Date
    /// Whether it lasts whole days.
    var isAllDay: Bool
    /// The calendar to put it in.
    var calendarID: String
    /// Where it is, if given.
    var location: String?
    /// Notes, if given.
    var notes: String?
}

/// Whether the app may read the user's calendars or reminders.
enum CalendarAccess: Equatable, Sendable {
    /// The user hasn't been asked yet.
    case notDetermined
    /// Full access was granted.
    case granted
    /// Access was refused, restricted, or only write access was given.
    case denied
}
