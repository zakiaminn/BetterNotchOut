// CoreGraphics provides sizes.
import CoreGraphics
// Foundation provides IDs and localized strings.
import Foundation
// NotchKit provides typed settings and the kinds of glances.
import NotchKit
// NotchUI provides the plate's styles.
import NotchUI

/// What a desktop widget shows.
enum DesktopWidgetKind: String, Codable, CaseIterable, Identifiable, Sendable {
    /// The time here.
    case clock
    /// The time elsewhere.
    case worldClock
    /// What's playing, with its lyrics.
    case music
    /// The weather.
    case weather
    /// Sunrise and sunset.
    case sun
    /// The month and what's next.
    case calendar
    /// The Mac's battery and those of its devices.
    case batteries
    /// Processor, memory and the rest.
    case system
    /// A photo, or a folder of them.
    case photo

    /// The kind itself.
    var id: String { rawValue }

    /// Its name.
    var title: String {
        // One each. Those that show another feature's data share its name.
        switch self {
        // Our own.
        case .clock: String(localized: "Clock", bundle: .module)
        // The feature's.
        case .worldClock: GlanceKind.clocks.title
        // The feature's.
        case .music: GlanceKind.music.title
        // The feature's.
        case .weather: GlanceKind.weather.title
        // Our own.
        case .sun: String(localized: "Sunrise and Sunset", bundle: .module)
        // Our own.
        case .calendar: String(localized: "Calendar", bundle: .module)
        // Our own.
        case .batteries: String(localized: "Batteries", bundle: .module)
        // The feature's.
        case .system: GlanceKind.system.title
        // Our own.
        case .photo: String(localized: "Photo", bundle: .module)
        }
    }

    /// Its symbol.
    var systemImage: String {
        // One each.
        switch self {
        // A clock.
        case .clock: "clock"
        // A globe.
        case .worldClock: GlanceKind.clocks.systemImage
        // A note.
        case .music: GlanceKind.music.systemImage
        // Sun and cloud.
        case .weather: GlanceKind.weather.systemImage
        // The sun at the horizon.
        case .sun: "sunrise.fill"
        // A page.
        case .calendar: "calendar"
        // A battery.
        case .batteries: GlanceKind.battery.systemImage
        // A gauge.
        case .system: GlanceKind.system.systemImage
        // A picture.
        case .photo: "photo"
        }
    }

    /// The glances it shows. None for what it knows by itself.
    var glances: Set<GlanceKind> {
        // One each.
        switch self {
        // The Mac's own clock, and files.
        case .clock, .photo: []
        // The chosen cities.
        case .worldClock: [.clocks]
        // The song.
        case .music: [.music]
        // The sun comes with the weather.
        case .weather, .sun: [.weather]
        // The events.
        case .calendar: [.events]
        // Both kinds of batteries.
        case .batteries: [.battery, .devices]
        // The meters.
        case .system: [.system]
        }
    }

    /// The sizes that make sense, the first one being where it starts.
    var sizes: [DesktopWidgetSize] {
        // One each.
        switch self {
        // A face, digits, a large face.
        case .clock: [.small, .medium, .large]
        // One city, a few in a row, a list.
        case .worldClock: [.medium, .small, .tall, .large]
        // From a cover to a player with lyrics.
        case .music: [.medium, .small, .large, .extraLarge]
        // Now, and the next days.
        case .weather: [.small, .medium, .large]
        // The arc.
        case .sun: [.small, .medium]
        // Today, and the month.
        case .calendar: [.medium, .small, .tall, .large]
        // Rings, and a list.
        case .batteries: [.small, .medium, .large]
        // Rings, and a list.
        case .system: [.small, .medium, .tall, .large]
        // Every one.
        case .photo: [.medium, .small, .tall, .large, .extraLarge]
        }
    }
}

/// How large a widget is. All of them fit one grid, so any two line up.
enum DesktopWidgetSize: String, Codable, CaseIterable, Identifiable, Sendable {
    /// One cell.
    case small
    /// Two side by side.
    case medium
    /// Two on top of each other.
    case tall
    /// Two by two.
    case large
    /// Four by two.
    case extraLarge

    /// The side of one cell.
    static let cell: CGFloat = 156
    /// The space between two cells.
    static let gap: CGFloat = 14

    /// The size itself.
    var id: String { rawValue }

    /// Its name.
    var title: String {
        // One each.
        switch self {
        // One.
        case .small: String(localized: "Small", bundle: .module)
        // Two wide.
        case .medium: String(localized: "Medium", bundle: .module)
        // Two high.
        case .tall: String(localized: "Tall", bundle: .module)
        // Four.
        case .large: String(localized: "Large", bundle: .module)
        // Eight.
        case .extraLarge: String(localized: "Extra Large", bundle: .module)
        }
    }

    /// How many cells it takes.
    var cells: (columns: Int, rows: Int) {
        // One each.
        switch self {
        // One.
        case .small: (1, 1)
        // Two wide.
        case .medium: (2, 1)
        // Two high.
        case .tall: (1, 2)
        // Four.
        case .large: (2, 2)
        // Eight.
        case .extraLarge: (4, 2)
        }
    }

    /// Its size in points.
    var points: CGSize {
        // The cells and the gaps between them.
        CGSize(
            width: CGFloat(cells.columns) * (Self.cell + Self.gap) - Self.gap,
            height: CGFloat(cells.rows) * (Self.cell + Self.gap) - Self.gap)
    }
}

/// One widget on the desktop.
struct DesktopWidget: Codable, Equatable, Identifiable, Sendable {
    /// Its own ID, since there can be two of a kind.
    var id = UUID()
    /// What it shows.
    var kind: DesktopWidgetKind
    /// How large it is.
    var size: DesktopWidgetSize
    /// The display it's on. On a Mac without that display it's shown on the main one, and goes back later.
    var display: String
    /// How far its left edge is from the display's.
    var x: Double
    /// How far its top edge is from the display's.
    var y: Double
    /// The photo or the folder a photo widget shows.
    var photo: String?
}

/// How often a photo widget with a folder shows another photo.
enum DesktopPhotoPace: String, SettingValue, CaseIterable {
    /// Every five minutes.
    case fast
    /// Every hour.
    case hourly
    /// Every day.
    case daily

    /// The time between two photos.
    var seconds: TimeInterval {
        // One each.
        switch self {
        // Five minutes.
        case .fast: 300
        // An hour.
        case .hourly: 3600
        // A day.
        case .daily: 86_400
        }
    }

    /// Its name.
    var title: String {
        // One each.
        switch self {
        // Five minutes.
        case .fast: String(localized: "Every 5 minutes", bundle: .module)
        // An hour.
        case .hourly: String(localized: "Every hour", bundle: .module)
        // A day.
        case .daily: String(localized: "Every day", bundle: .module)
        }
    }
}

/// Settings of the desktop widgets. The widgets themselves are in a file.
enum DesktopWidgetsSettings {
    /// What's behind the widgets.
    static let plate = SettingKey<DesktopWidgetPlate>("desktopWidgets.plate", default: .glass)
    /// Whether they stay where they are.
    static let isLocked = SettingKey<Bool>("desktopWidgets.isLocked", default: false)
    /// Whether the music widget shows the line that's being sung.
    static let lyrics = SettingKey<Bool>("desktopWidgets.lyrics", default: true)
    /// How often the photo changes.
    static let photoPace = SettingKey<DesktopPhotoPace>("desktopWidgets.photoPace", default: .hourly)
}

/// What's behind the widgets.
enum DesktopWidgetPlate: String, SettingValue, CaseIterable {
    /// Glass, which lets the wallpaper through.
    case glass
    /// A dark plate.
    case solid

    /// The plate to draw.
    var style: WidgetPlateStyle { self == .glass ? .glass : .solid }
}
