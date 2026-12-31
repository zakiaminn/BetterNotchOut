// SwiftUI provides the colors.
import SwiftUI

/// Where a feature is found in Settings. Every feature names its group itself (`Feature.group`), so there's no list of
/// features anywhere, and one without a group doesn't compile (ADR 0001).
///
/// The sidebar shows the groups in this order. Ten or so is what fits there; a new feature almost always belongs to one
/// that's here.
public enum FeatureGroup: String, CaseIterable, Sendable {
    /// What plays, where it plays and how loud.
    case music
    /// What other apps and people have to say.
    case notifications
    /// The day: events, timers, breaks, and where the hours went.
    case calendar
    /// The Home tab, its cards, and notes and lists.
    case home
    /// What was copied, dropped or downloaded, and finding things.
    case files
    /// Displays, pictures and recordings of them, and the camera.
    case screen
    /// Windows, desktops, the menu bar and what lives on the desktop.
    case windows
    /// Typing, clicking and gestures.
    case keyboard
    /// The locked Mac.
    case lockScreen
    /// Power, and the machine itself.
    case battery
    /// Tools for people who build things.
    case code

    /// The page's stable ID, for links: `group.<name>`.
    public var pageID: String {
        // Apart from the core's pages and the features'.
        "group.\(rawValue)"
    }

    /// The name in the sidebar.
    var title: String {
        // Plain words for what's in it.
        switch self {
        case .music: String(localized: "Music & Sound", bundle: .texts)
        case .notifications: String(localized: "Notifications & Calls", bundle: .texts)
        case .calendar: String(localized: "Calendar & Time", bundle: .texts)
        case .home: String(localized: "Home & Notes", bundle: .texts)
        case .files: String(localized: "Clipboard, Files & Search", bundle: .texts)
        case .screen: String(localized: "Screen & Camera", bundle: .texts)
        case .windows: String(localized: "Windows & Desktop", bundle: .texts)
        case .keyboard: String(localized: "Keyboard & Mouse", bundle: .texts)
        case .lockScreen: String(localized: "Lock & Unlock", bundle: .texts)
        case .battery: String(localized: "Battery & Mac", bundle: .texts)
        case .code: String(localized: "Work & Code", bundle: .texts)
        }
    }

    /// The symbol in the sidebar.
    var systemImage: String {
        // Filled where there's a filled one, because it's white on a color.
        switch self {
        case .music: "music.note"
        case .notifications: "bell.fill"
        case .calendar: "calendar"
        case .home: "house.fill"
        case .files: "doc.on.clipboard.fill"
        case .screen: "display"
        case .windows: "macwindow"
        case .keyboard: "keyboard.fill"
        case .lockScreen: "lock.fill"
        case .battery: "battery.100percent"
        case .code: "hammer.fill"
        }
    }

    /// The color behind its symbol, and behind those of its features that are on.
    var tint: Color {
        // Neighbors in the sidebar differ.
        switch self {
        case .music: .pink
        case .notifications: .red
        case .calendar: .orange
        case .home: .brown
        case .files: .blue
        case .screen: .purple
        case .windows: .indigo
        case .keyboard: Color(nsColor: .systemGray)
        case .lockScreen: .teal
        case .battery: .green
        case .code: Color(nsColor: .darkGray)
        }
    }
}
