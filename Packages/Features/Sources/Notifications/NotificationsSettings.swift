// Foundation provides dates.
import Foundation
// NotchKit provides the setting types.
import NotchKit
// SystemBridge provides the banners and stored notifications.
import SystemBridge

/// How a notification appears on the island.
enum NotificationSize: String, CaseIterable, Sendable, SettingValue {
    /// All of it at once.
    case full
    /// One line that opens up under the pointer.
    case compact
}

/// The Notifications feature's settings.
enum NotificationsSettings {
    /// How a notification appears.
    static let size = SettingKey<NotificationSize>("notifications.size", default: .full)
    /// How long it stays, in seconds.
    static let seconds = SettingKey<Double>("notifications.seconds", default: 5)
    /// Hide macOS's own banner while the island shows it.
    static let hidesBanners = SettingKey<Bool>("notifications.hidesBanners", default: true)
    /// Also show what macOS keeps quiet during a Focus (needs Full Disk Access).
    static let duringFocus = SettingKey<Bool>("notifications.duringFocus", default: false)
    /// A red number beside the notch for notifications not looked at yet.
    static let showsBadge = SettingKey<Bool>("notifications.showsBadge", default: true)
    /// Apps that never show on the island, by bundle ID; macOS shows their banners as always.
    static let mutedApps = SettingKey<[String]>("notifications.mutedApps", default: [])
    /// What was removed from the list or cleared, as JSON (`RemovedNotifications`): macOS's numbers and
    /// identifiers and a date, no words and no apps. True for this Mac only, so no backup has it.
    static let removed = SettingKey<String>("notifications.removed", default: "")
}

/// A notification in the island's list. Kept in memory only, never on disk.
struct MirroredNotification: Identifiable, Equatable, Sendable {
    /// Notification Center's identifier for it.
    let id: String
    /// The app's name.
    var appName: String
    /// The app's bundle ID, when known.
    var bundleID: String?
    /// The first line.
    let title: String
    /// The second line, or empty.
    let subtitle: String
    /// The text, or empty.
    let body: String
    /// When it came.
    let date: Date
    /// Its own buttons, which work while macOS shows it.
    var actions: [BannerAction] = []
    /// Its identifier in macOS's list; nil while only its banner is known.
    var listID: String?
    /// Its number there. macOS gives the same one again after it has taken the newest entry out.
    var number: Int64?
    /// The name the app gave its request, from macOS's list; nil when there's none.
    var requestID: String?
    /// The app wanted no banner for it.
    var isQuiet = false

    /// Whether another is the same notification: the same identifier, or the same words at almost the same time.
    /// - Parameter other: The other.
    func isSame(as other: MirroredNotification) -> Bool {
        // The same for sure.
        if id == other.id { return true }
        // Both are from macOS's list, where each has an identifier of its own: two messages may say the same.
        if let listID, let otherID = other.listID { return listID == otherID }
        // The banner and macOS's list may name one notification differently.
        return title == other.title && body == other.body && abs(date.timeIntervalSince(other.date)) < 15
    }

    /// Whether this is another once more: the app asked for the same thing under the same name, and macOS
    /// took the earlier one out of its list. With other words it's something new, because some apps use
    /// one name for a whole chat.
    /// - Parameter other: The other.
    func isRenewal(of other: MirroredNotification) -> Bool {
        // Two entries of one app, under one name.
        requestID != nil && requestID == other.requestID && bundleID == other.bundleID && id != other.id
            // With the same words.
            && title == other.title && subtitle == other.subtitle && body == other.body
    }
}

extension StoredNotification {
    /// What an entry is known by: its banner's identifier, or a name made of its number.
    var listID: String {
        // Nearly every entry has the first.
        bannerID.isEmpty ? "stored.\(id)" : bannerID
    }
}
