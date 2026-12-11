// NotchKit provides SettingKey and SettingValue.
import NotchKit

/// Where the tasks come from (CAL-07).
enum TaskSourceKind: String, CaseIterable, Sendable, SettingValue {
    /// Apple Reminders, through EventKit.
    case appleReminders
    /// Todoist, through its API and the user's personal token.
    case todoist
}

/// The Reminders feature's settings (CAL-07).
enum RemindersSettings {
    /// Where the tasks come from.
    static let source = SettingKey<TaskSourceKind>("reminders.source", default: .appleReminders)
    /// The Reminders list new reminders go to; empty means macOS's default list.
    static let reminderList = SettingKey<String>("reminders.list", default: "")
    /// The Todoist project new tasks go to; empty means the Inbox.
    static let todoistProject = SettingKey<String>("reminders.todoistProject", default: "")
    /// The Keychain account the Todoist token is saved under (never in settings).
    static let todoistTokenAccount = "reminders.todoist.token"
}
