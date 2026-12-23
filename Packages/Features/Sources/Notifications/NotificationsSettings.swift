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

    /// Whether another is the same notification: the same identifier, or the same words at almost the same time.
    /// - Parameter other: The other.
    func isSame(as other: MirroredNotification) -> Bool {
        // The banner and macOS's list may name one notification differently.
        id == other.id
            || (title == other.title && body == other.body && abs(date.timeIntervalSince(other.date)) < 15)
    }
}
