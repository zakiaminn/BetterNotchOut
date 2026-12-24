// Foundation provides dates.
import Foundation
// NotchKit provides the data features offer.
import NotchKit

/// Everything the lock screen can show at one moment, read from the features that offer it. In the
/// preview, made-up examples stand in for what isn't there right now.
@MainActor
struct LockWidgetsData {
    /// What's playing.
    let music: MusicGlance?
    /// The timers.
    let timers: [TimerGlance]
    /// The next events within a day.
    let events: [EventGlance]
    /// What's due.
    let reminders: [ReminderGlance]
    /// The Focus that's on.
    let focus: FocusGlance?
    /// The weather.
    let weather: WeatherGlance?
    /// This Mac's battery.
    let battery: BatteryGlance?
    /// The batteries of what's connected.
    let devices: [DeviceGlance]

    /// Reads all of it.
    /// - Parameters:
    ///   - glances: What features offer.
    ///   - now: The time.
    ///   - isPreview: Whether examples stand in for what's missing.
    init(_ glances: GlanceCenter, now: Date, isPreview: Bool) {
        // Examples, only when they're wanted.
        let sample = isPreview ? LockWidgetsSample(now: now) : nil
        // What's playing.
        music = glances.music?.read() ?? sample?.music
        // The timers.
        timers = glances.timers?.read() ?? sample?.timers ?? []
        // Events that aren't over and start within a day.
        let events = (glances.events?.read() ?? []).filter { $0.end > now && $0.start < now.addingTimeInterval(86_400) }
        // Or examples.
        self.events = events.isEmpty ? sample?.events ?? [] : events
        // What's due.
        let reminders = glances.reminders?.read() ?? []
        // Or examples.
        self.reminders = reminders.isEmpty ? sample?.reminders ?? [] : reminders
        // The Focus.
        focus = glances.focus?.read() ?? sample?.focus
        // The weather.
        weather = glances.weather?.read() ?? sample?.weather
        // The battery.
        battery = glances.battery?.read() ?? sample?.battery
        // Devices.
        devices = glances.devices?.read() ?? sample?.devices ?? []
    }

    /// Whether a card has anything to show. Cards without anything aren't on the lock screen.
    /// - Parameter kind: Which card.
    func has(_ kind: GlanceKind) -> Bool {
        // Each of them.
        switch kind {
        // A track.
        case .music: music != nil
        // A timer.
        case .timers: !timers.isEmpty
        // An event.
        case .events: !events.isEmpty
        // Something due.
        case .reminders: !reminders.isEmpty
        // A Focus.
        case .focus: focus != nil
        // A report.
        case .weather: weather != nil
        // A battery.
        case .battery: battery != nil
        // Something connected.
        case .devices: !devices.isEmpty
        // Not on the lock screen.
        case .system, .clocks: false
        }
    }
}

/// Examples for the preview, so the layout can be judged before there's an event or a song.
@MainActor
private struct LockWidgetsSample {
    /// The time the examples are made for.
    let now: Date

    /// A song that doesn't move.
    var music: MusicGlance {
        // Made up, half way through.
        MusicGlance(
            title: String(localized: "Song Title", bundle: .module),
            subtitle: String(localized: "Artist", bundle: .module), isPlaying: false, duration: 200,
            lyrics: (0..<6).map { index in
                // Placeholder lines.
                GlanceLyric(
                    time: Double(index) * 20,
                    text: String(localized: "Line \(index + 1) of the lyrics", bundle: .module))
            }, position: { _ in 80 }, lyricIndex: { _ in 2 }, lyricDates: { _ in [] }, control: { _ in })
    }

    /// A paused timer.
    var timers: [TimerGlance] {
        // A quarter of an hour, partly gone.
        [
            TimerGlance(
                id: "sample", title: GlanceKind.timers.title, systemImage: "timer", isPaused: true,
                seconds: { _ in 754 }, progress: { _ in 0.4 })
        ]
    }

    /// Two events.
    var events: [EventGlance] {
        // In a while, and after that.
        [(1, 2), (3, 4)].map { start, end in
            // Hours from now.
            EventGlance(
                id: "sample\(start)", title: String(localized: "Event", bundle: .module),
                start: now.addingTimeInterval(Double(start) * 3600), end: now.addingTimeInterval(Double(end) * 3600))
        }
    }

    /// Two reminders.
    var reminders: [ReminderGlance] {
        // Due today.
        (1...2).map { index in
            // Without a time.
            ReminderGlance(
                id: "sample\(index)", title: String(localized: "Reminder", bundle: .module), due: now, hasTime: false)
        }
    }

    /// A Focus.
    var focus: FocusGlance {
        // The one everybody has.
        FocusGlance(name: String(localized: "Do Not Disturb", bundle: .module), systemImage: "moon.fill")
    }

    /// The weather.
    var weather: WeatherGlance {
        // A fair day, with a sunset later.
        WeatherGlance(
            place: String(localized: "Your city", bundle: .module), temperature: "18°",
            condition: String(localized: "Some clouds", bundle: .module), systemImage: "cloud.sun.fill", high: "21°",
            low: "12°", sunsets: [now.addingTimeInterval(3 * 3600)])
    }

    /// A battery.
    var battery: BatteryGlance {
        // Mostly full.
        BatteryGlance(percent: 82, isCharging: false, isPluggedIn: false)
    }

    /// Two devices.
    var devices: [DeviceGlance] {
        // One of them is low.
        [
            DeviceGlance(
                id: "sample1", name: String(localized: "Headphones", bundle: .module), percent: 64,
                systemImage: "headphones"),
            DeviceGlance(
                id: "sample2", name: String(localized: "Mouse", bundle: .module), percent: 18,
                systemImage: "computermouse"),
        ]
    }
}
