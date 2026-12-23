// AppKit provides the cover's NSImage.
import AppKit
// NotchUI provides RGBAColor.
import NotchUI

/// A line of a song's words.
public struct GlanceLyric: Equatable, Sendable {
    /// When it's sung, in seconds from the start.
    public let time: TimeInterval
    /// The words.
    public let text: String
    /// The words in the user's language, if known.
    public let translation: String?

    /// Creates a line.
    /// - Parameters:
    ///   - time: When it's sung.
    ///   - text: The words.
    ///   - translation: The translated words.
    public init(time: TimeInterval, text: String, translation: String? = nil) {
        // When.
        self.time = time
        // What.
        self.text = text
        // In the user's language.
        self.translation = translation
    }
}

/// What the buttons on a music widget do.
public enum GlanceMusicControl: Sendable {
    /// Pause or go on.
    case playPause
    /// The next track.
    case next
    /// The previous track.
    case previous
}

/// What's playing.
public struct MusicGlance {
    /// The track's title.
    public let title: String
    /// Artist and album.
    public let subtitle: String
    /// The cover, small, if there is one.
    public let artwork: NSImage?
    /// The cover as large as it came, for a whole screen; read when it's needed.
    public let largeArtwork: @MainActor () -> NSImage?
    /// The cover's color.
    public let accent: RGBAColor?
    /// Whether it's playing.
    public let isPlaying: Bool
    /// The track's length in seconds, if known.
    public let duration: TimeInterval?
    /// The song's words, if known.
    public let lyrics: [GlanceLyric]
    /// Where the track is at a moment, in seconds.
    public let position: @MainActor (Date) -> TimeInterval?
    /// Which line is sung at a moment.
    public let lyricIndex: @MainActor (Date) -> Int?
    /// When the lines after a moment begin; empty while paused.
    public let lyricDates: @MainActor (Date) -> [Date]
    /// Presses a button.
    public let control: @MainActor (GlanceMusicControl) -> Void

    /// Describes what's playing.
    /// - Parameters:
    ///   - title: The title.
    ///   - subtitle: Artist and album.
    ///   - artwork: The cover, small.
    ///   - largeArtwork: The cover as large as it came.
    ///   - accent: The cover's color.
    ///   - isPlaying: Whether it's playing.
    ///   - duration: The length.
    ///   - lyrics: The words.
    ///   - position: Where the track is at a moment.
    ///   - lyricIndex: Which line is sung at a moment.
    ///   - lyricDates: When the next lines begin.
    ///   - control: Presses a button.
    public init(
        title: String, subtitle: String = "", artwork: NSImage? = nil,
        largeArtwork: @escaping @MainActor () -> NSImage? = { nil }, accent: RGBAColor? = nil,
        isPlaying: Bool = true, duration: TimeInterval? = nil, lyrics: [GlanceLyric] = [],
        position: @escaping @MainActor (Date) -> TimeInterval? = { _ in nil },
        lyricIndex: @escaping @MainActor (Date) -> Int? = { _ in nil },
        lyricDates: @escaping @MainActor (Date) -> [Date] = { _ in [] },
        control: @escaping @MainActor (GlanceMusicControl) -> Void = { _ in }
    ) {
        // The title.
        self.title = title
        // Artist and album.
        self.subtitle = subtitle
        // The cover.
        self.artwork = artwork
        // Large, when asked for.
        self.largeArtwork = largeArtwork
        // Its color.
        self.accent = accent
        // Playing or paused.
        self.isPlaying = isPlaying
        // The length.
        self.duration = duration
        // The words.
        self.lyrics = lyrics
        // The place.
        self.position = position
        // The line.
        self.lyricIndex = lyricIndex
        // The next lines.
        self.lyricDates = lyricDates
        // The buttons.
        self.control = control
    }
}

/// A running or paused timer.
public struct TimerGlance: Identifiable {
    /// Which one.
    public let id: String
    /// What it's called.
    public let title: String
    /// The symbol.
    public let systemImage: String
    /// Whether it stands still.
    public let isPaused: Bool
    /// Whether it counts up (a stopwatch) instead of down.
    public let countsUp: Bool
    /// The seconds to show at a moment.
    public let seconds: @MainActor (Date) -> TimeInterval
    /// How much is done, from 0 to 1, at a moment; nil when there's no end.
    public let progress: @MainActor (Date) -> Double?

    /// Describes a timer.
    /// - Parameters:
    ///   - id: Which one.
    ///   - title: What it's called.
    ///   - systemImage: The symbol.
    ///   - isPaused: Whether it stands still.
    ///   - countsUp: Whether it counts up.
    ///   - seconds: The seconds to show at a moment.
    ///   - progress: How much is done at a moment.
    public init(
        id: String, title: String, systemImage: String = "timer", isPaused: Bool = false, countsUp: Bool = false,
        seconds: @escaping @MainActor (Date) -> TimeInterval,
        progress: @escaping @MainActor (Date) -> Double? = { _ in nil }
    ) {
        // Which one.
        self.id = id
        // Its name.
        self.title = title
        // Its symbol.
        self.systemImage = systemImage
        // Paused or not.
        self.isPaused = isPaused
        // Up or down.
        self.countsUp = countsUp
        // The seconds.
        self.seconds = seconds
        // The share.
        self.progress = progress
    }
}

/// An event in the calendar.
public struct EventGlance: Identifiable, Equatable, Sendable {
    /// Which one.
    public let id: String
    /// What it's called. Private: hide it when the user asks for that.
    public let title: String
    /// When it begins.
    public let start: Date
    /// When it ends.
    public let end: Date
    /// Whether it lasts all day.
    public let isAllDay: Bool
    /// Its calendar's color.
    public let color: RGBAColor?

    /// Describes an event.
    /// - Parameters:
    ///   - id: Which one.
    ///   - title: What it's called.
    ///   - start: When it begins.
    ///   - end: When it ends.
    ///   - isAllDay: Whether it lasts all day.
    ///   - color: Its calendar's color.
    public init(id: String, title: String, start: Date, end: Date, isAllDay: Bool = false, color: RGBAColor? = nil) {
        // Which one.
        self.id = id
        // Its name.
        self.title = title
        // From.
        self.start = start
        // To.
        self.end = end
        // All day.
        self.isAllDay = isAllDay
        // Its color.
        self.color = color
    }
}

/// A reminder that's still to do.
public struct ReminderGlance: Identifiable, Equatable, Sendable {
    /// Which one.
    public let id: String
    /// What to do. Private: hide it when the user asks for that.
    public let title: String
    /// When it's due, if ever.
    public let due: Date?
    /// Whether that's a time and not just a day.
    public let hasTime: Bool

    /// Describes a reminder.
    /// - Parameters:
    ///   - id: Which one.
    ///   - title: What to do.
    ///   - due: When it's due.
    ///   - hasTime: Whether that's a time.
    public init(id: String, title: String, due: Date? = nil, hasTime: Bool = false) {
        // Which one.
        self.id = id
        // What.
        self.title = title
        // When.
        self.due = due
        // Day or time.
        self.hasTime = hasTime
    }
}

/// The Focus that's on.
public struct FocusGlance: Equatable, Sendable {
    /// Its name.
    public let name: String
    /// Its symbol.
    public let systemImage: String

    /// Describes a Focus.
    /// - Parameters:
    ///   - name: Its name.
    ///   - systemImage: Its symbol.
    public init(name: String, systemImage: String) {
        // The name.
        self.name = name
        // The symbol.
        self.systemImage = systemImage
    }
}

/// The weather now and today.
public struct WeatherGlance: Equatable, Sendable {
    /// A day of the forecast.
    public struct Day: Identifiable, Equatable, Sendable {
        /// Which day.
        public let date: Date
        /// The symbol.
        public let systemImage: String
        /// The highest, written out.
        public let high: String
        /// The lowest, written out.
        public let low: String

        /// Days are told apart by their date.
        public var id: Date {
            // Its date.
            date
        }

        /// Describes a day.
        /// - Parameters:
        ///   - date: Which day.
        ///   - systemImage: The symbol.
        ///   - high: The highest, written out.
        ///   - low: The lowest, written out.
        public init(date: Date, systemImage: String, high: String, low: String) {
            // Which day.
            self.date = date
            // How it looks.
            self.systemImage = systemImage
            // Up to.
            self.high = high
            // Down to.
            self.low = low
        }
    }

    /// Where, if known.
    public let place: String
    /// The temperature, written out.
    public let temperature: String
    /// The sky in words.
    public let condition: String
    /// The symbol.
    public let systemImage: String
    /// Today's highest, written out.
    public let high: String?
    /// Today's lowest, written out.
    public let low: String?
    /// The coming days, today first.
    public let days: [Day]
    /// Sunrises, today's and later ones.
    public let sunrises: [Date]
    /// Sunsets, today's and later ones.
    public let sunsets: [Date]
    /// The place's time zone, which the sun's times are written in.
    public let timeZone: TimeZone

    /// Describes the weather.
    /// - Parameters:
    ///   - place: Where.
    ///   - temperature: How warm.
    ///   - condition: The sky in words.
    ///   - systemImage: The symbol.
    ///   - high: Today's highest.
    ///   - low: Today's lowest.
    ///   - days: The coming days, today first.
    ///   - sunrises: Sunrises, from today.
    ///   - sunsets: Sunsets, from today.
    ///   - timeZone: The place's time zone.
    public init(
        place: String, temperature: String, condition: String, systemImage: String, high: String? = nil,
        low: String? = nil, days: [Day] = [], sunrises: [Date] = [], sunsets: [Date] = [],
        timeZone: TimeZone = .current
    ) {
        // Where.
        self.place = place
        // How warm.
        self.temperature = temperature
        // In words.
        self.condition = condition
        // As a symbol.
        self.systemImage = systemImage
        // Up to.
        self.high = high
        // Down to.
        self.low = low
        // Later.
        self.days = days
        // Up.
        self.sunrises = sunrises
        // Down.
        self.sunsets = sunsets
        // Its clock.
        self.timeZone = timeZone
    }

    /// The sun's next rise or set after a moment, whichever comes first.
    /// - Parameter date: The moment.
    public func nextSun(after date: Date) -> (isRise: Bool, date: Date)? {
        // The next of each.
        let rise = sunrises.filter { $0 > date }.min()
        // Down.
        let set = sunsets.filter { $0 > date }.min()
        // Whichever comes first.
        switch (rise, set) {
        // Both known.
        case (.some(let rise), .some(let set)): return rise < set ? (true, rise) : (false, set)
        // Only one.
        case (.some(let rise), nil): return (true, rise)
        // Only the other.
        case (nil, .some(let set)): return (false, set)
        // Neither.
        case (nil, nil): return nil
        }
    }
}

/// The Mac's battery.
public struct BatteryGlance: Equatable, Sendable {
    /// How full, from 0 to 100.
    public let percent: Int
    /// Whether it's charging.
    public let isCharging: Bool
    /// Whether the power adapter is in.
    public let isPluggedIn: Bool
    /// The time left or to full, written out; empty when unknown.
    public let detail: String

    /// Describes the battery.
    /// - Parameters:
    ///   - percent: How full.
    ///   - isCharging: Whether it's charging.
    ///   - isPluggedIn: Whether the adapter is in.
    ///   - detail: The time left or to full.
    public init(percent: Int, isCharging: Bool = false, isPluggedIn: Bool = false, detail: String = "") {
        // How full.
        self.percent = percent
        // Filling.
        self.isCharging = isCharging
        // Plugged in.
        self.isPluggedIn = isPluggedIn
        // For how long.
        self.detail = detail
    }
}

/// The battery of a mouse, headphones or another device.
public struct DeviceGlance: Identifiable, Equatable, Sendable {
    /// Which one.
    public let id: String
    /// Its name.
    public let name: String
    /// How full, from 0 to 100.
    public let percent: Int
    /// Its symbol.
    public let systemImage: String

    /// Describes a device.
    /// - Parameters:
    ///   - id: Which one.
    ///   - name: Its name.
    ///   - percent: How full.
    ///   - systemImage: Its symbol.
    public init(id: String, name: String, percent: Int, systemImage: String) {
        // Which one.
        self.id = id
        // Its name.
        self.name = name
        // How full.
        self.percent = percent
        // Its symbol.
        self.systemImage = systemImage
    }
}

/// How busy the Mac is.
public struct SystemGlance: Equatable, Sendable {
    /// One thing that's measured.
    public struct Meter: Identifiable, Equatable, Sendable {
        /// Its short name.
        public let name: String
        /// Its symbol.
        public let systemImage: String
        /// How full, from 0 to 1.
        public let level: Double
        /// The value, written out.
        public let text: String

        /// Meters are told apart by their names.
        public var id: String {
            // Its name.
            name
        }

        /// Describes a meter.
        /// - Parameters:
        ///   - name: Its short name.
        ///   - systemImage: Its symbol.
        ///   - level: How full.
        ///   - text: The value, written out.
        public init(name: String, systemImage: String, level: Double, text: String) {
            // The name.
            self.name = name
            // The symbol.
            self.systemImage = systemImage
            // The level.
            self.level = level
            // The text.
            self.text = text
        }
    }

    /// The meters, the most important first.
    public let meters: [Meter]
    /// How busy the processor is, from 0 to 1.
    public let processor: Double

    /// Describes the Mac.
    /// - Parameters:
    ///   - meters: The meters.
    ///   - processor: How busy the processor is.
    public init(meters: [Meter], processor: Double) {
        // The meters.
        self.meters = meters
        // The processor.
        self.processor = processor
    }
}

/// A city's clock.
public struct ClockGlance: Identifiable, Equatable, Sendable {
    /// Which one.
    public let id: String
    /// The city.
    public let name: String
    /// Its time zone.
    public let timeZone: TimeZone

    /// Describes a clock.
    /// - Parameters:
    ///   - id: Which one.
    ///   - name: The city.
    ///   - timeZone: Its time zone.
    public init(id: String, name: String, timeZone: TimeZone) {
        // Which one.
        self.id = id
        // Where.
        self.name = name
        // Its time.
        self.timeZone = timeZone
    }
}
