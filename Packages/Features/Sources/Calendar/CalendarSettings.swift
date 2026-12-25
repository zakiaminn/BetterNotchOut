// NotchKit provides SettingKey.
import NotchKit

/// How long the upcoming-event island stays once the event has started (CAL-04).
enum UpcomingIslandEnd: String, CaseIterable, Sendable, SettingValue {
    /// Only the countdown; it goes when the event starts.
    case atStart
    /// A ring while the event runs; it goes when the event ends.
    case atEnd
    /// It stays (through the event and after) until the user joins or dismisses it.
    case untilDismissed
}

/// What the menu bar calendar shows (CAL-06).
enum MenuBarCalendarStyle: String, CaseIterable, Sendable, SettingValue {
    /// The next meeting and a countdown, falling back to the date.
    case nextMeeting
    /// A calendar icon with today's date in it.
    case dateIcon
    /// The date icon followed by the next meeting.
    case both
}

/// The Calendar feature's settings.
enum CalendarSettings {
    /// System calendars and remote calendars the user hid, by calendar ID.
    static let hiddenCalendars = SettingKey<[String]>("calendar.hiddenCalendars", default: [])
    /// The .ics subscriptions, as JSON (`ICSSubscription`); links are in the Keychain.
    static let subscriptions = SettingKey<String>("calendar.subscriptions", default: "")
    /// The CalDAV accounts, as JSON (`CalDAVAccount`); passwords are in the Keychain.
    static let caldavAccounts = SettingKey<String>("calendar.caldavAccounts", default: "")
    /// How many days the agenda shows, starting today.
    static let agendaDays = SettingKey<Int>("calendar.agendaDays", default: 7)
    /// Whether due reminders show inline in the agenda (CAL-01).
    static let showReminders = SettingKey<Bool>("calendar.showReminders", default: true)
    /// Whether events the user declined still show (greyed out).
    static let showDeclined = SettingKey<Bool>("calendar.showDeclined", default: false)
    /// The calendar new events go to; empty means the system default.
    static let defaultCalendar = SettingKey<String>("calendar.defaultCalendar", default: "")
    /// How long a new timed event lasts when the text doesn't say, in minutes.
    static let defaultDuration = SettingKey<Int>("calendar.defaultDuration", default: 60)
    /// Whether the closed island counts down to the next event (CAL-04).
    static let islandEnabled = SettingKey<Bool>("calendar.island.enabled", default: true)
    /// How many minutes before the start the countdown appears.
    static let islandLeadMinutes = SettingKey<Int>("calendar.island.leadMinutes", default: 10)
    /// The lead times offered.
    static let islandLeadChoices = [1, 2, 5, 10, 15, 30, 60]
    /// When the island lets go of the event.
    static let islandEnd = SettingKey<UpcomingIslandEnd>("calendar.island.end", default: .atEnd)
    /// The events that were dismissed or joined on the island, as JSON (`DismissedEvents`): fingerprints and
    /// dates, no titles. True for this Mac only, so no backup has it.
    static let islandDismissed = SettingKey<String>("calendar.island.dismissed", default: "")
    /// Whether the full-screen alert is on (CAL-05). Off by default: it takes over every display.
    static let alertEnabled = SettingKey<Bool>("calendar.alert.enabled", default: false)
    /// Whether only events with a meeting link get the full-screen alert.
    static let alertOnlyWithLink = SettingKey<Bool>("calendar.alert.onlyWithLink", default: true)
    /// How many minutes before the start the alert appears (0 is at the start).
    static let alertMinutesBefore = SettingKey<Int>("calendar.alert.minutesBefore", default: 1)
    /// The alert times offered.
    static let alertChoices = [0, 1, 2, 5, 10]
    /// Whether the menu bar calendar is on (CAL-06).
    static let menuBarEnabled = SettingKey<Bool>("calendar.menuBar.enabled", default: false)
    /// What the menu bar item shows.
    static let menuBarStyle = SettingKey<MenuBarCalendarStyle>("calendar.menuBar.style", default: .nextMeeting)
    /// How many days of events the menu lists.
    static let menuBarDays = SettingKey<Int>("calendar.menuBar.days", default: 3)
    /// How often remote calendars refresh, in seconds.
    static let remoteRefreshInterval: Double = 30 * 60
}
