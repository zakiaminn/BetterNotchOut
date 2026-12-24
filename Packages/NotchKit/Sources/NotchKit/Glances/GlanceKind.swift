// Foundation provides localized names.
import Foundation

/// The kinds of data features offer to widgets, one for each slot of the `GlanceCenter`.
public enum GlanceKind: String, CaseIterable, Sendable {
    /// What's playing.
    case music
    /// Countdowns, the Pomodoro and the stopwatch.
    case timers
    /// The next events.
    case events
    /// What's due.
    case reminders
    /// The Focus that's on.
    case focus
    /// The weather.
    case weather
    /// This Mac's battery.
    case battery
    /// The batteries of what's connected.
    case devices
    /// How busy the Mac is.
    case system
    /// The time in other cities.
    case clocks

    /// How often it has to be asked for fresh data while somebody looks; nil when changes come by
    /// themselves.
    public var refreshInterval: Duration? {
        // Only two need asking.
        switch self {
        // Load changes all the time; every five seconds is enough for a widget.
        case .system: .seconds(5)
        // The feature decides whether its report is too old.
        case .weather: .seconds(15 * 60)
        // The rest are told about changes.
        default: nil
        }
    }

    /// Its name, as a card or a widget is called.
    public var title: String {
        // One each.
        switch self {
        // What's playing.
        case .music: String(localized: "Now Playing", bundle: .module)
        // Running timers.
        case .timers: String(localized: "Timer", bundle: .module)
        // The next events.
        case .events: String(localized: "Up Next", bundle: .module)
        // What's due.
        case .reminders: String(localized: "Reminders", bundle: .module)
        // The Focus.
        case .focus: String(localized: "Focus", bundle: .module)
        // The weather.
        case .weather: String(localized: "Weather", bundle: .module)
        // This Mac's.
        case .battery: String(localized: "Battery", bundle: .module)
        // Everything else's.
        case .devices: String(localized: "Device Batteries", bundle: .module)
        // The load.
        case .system: String(localized: "System", bundle: .module)
        // Other cities.
        case .clocks: String(localized: "World Clock", bundle: .module)
        }
    }

    /// Its symbol.
    public var systemImage: String {
        // One each.
        switch self {
        // A note.
        case .music: "music.note"
        // A timer.
        case .timers: "timer"
        // A calendar.
        case .events: "calendar"
        // A list.
        case .reminders: "checklist"
        // The moon.
        case .focus: "moon.fill"
        // The sky.
        case .weather: "cloud.sun.fill"
        // A battery.
        case .battery: "battery.100percent"
        // Headphones.
        case .devices: "headphones"
        // A gauge.
        case .system: "gauge.medium"
        // The globe.
        case .clocks: "globe"
        }
    }

    /// The feature that offers it, so a widget can say what to turn on.
    public var featureID: FeatureID {
        // Their IDs.
        switch self {
        // The player.
        case .music: "nowPlaying"
        // The timers.
        case .timers: "timer"
        // The calendar.
        case .events: "calendar"
        // The reminders.
        case .reminders: "reminders"
        // The Focus modes.
        case .focus: "focusModes"
        // The weather.
        case .weather: "weather"
        // The Mac's battery.
        case .battery: "battery"
        // Everything else's.
        case .devices: "deviceBatteries"
        // The monitor.
        case .system: "systemMonitor"
        // The world clock.
        case .clocks: "worldclock"
        }
    }
}

extension GlanceCenter {
    /// Whether the feature behind a kind is on.
    /// - Parameter kind: Which kind.
    public func isOffered(_ kind: GlanceKind) -> Bool {
        // Its slot.
        switch kind {
        // Music.
        case .music: music != nil
        // Timers.
        case .timers: timers != nil
        // Events.
        case .events: events != nil
        // Reminders.
        case .reminders: reminders != nil
        // Focus.
        case .focus: focus != nil
        // Weather.
        case .weather: weather != nil
        // The battery.
        case .battery: battery != nil
        // Devices.
        case .devices: devices != nil
        // Load.
        case .system: system != nil
        // Clocks.
        case .clocks: clocks != nil
        }
    }

    /// Says that kinds of data are on screen, until the subscription is canceled: features that load on
    /// demand load, and the ones that have to be asked are asked again and again.
    /// - Parameter kinds: What's on screen.
    public func watch(_ kinds: Set<GlanceKind>) -> ChangeSubscription {
        // Each of them is on screen.
        for kind in kinds { note(kind, isShown: true) }
        // And asked regularly, where that's needed.
        let loops = kinds.compactMap { kind in
            // Only some.
            kind.refreshInterval.map { interval in
                // One loop each.
                Task { [weak self] in
                    // Until nobody looks.
                    while !Task.isCancelled {
                        // Fresh data.
                        await self?.refresh(kind)
                        // Then a pause that macOS can put together with others.
                        try? await Task.sleep(for: interval, tolerance: interval / 5)
                    }
                }
            }
        }
        // Until canceled.
        return ChangeSubscription { [weak self] in
            // No more asking.
            for loop in loops { loop.cancel() }
            // Off screen.
            for kind in kinds { self?.note(kind, isShown: false) }
        }
    }

    /// Asks a kind's feature for fresh data.
    /// - Parameter kind: Which kind.
    private func refresh(_ kind: GlanceKind) async {
        // Only the two that need it.
        switch kind {
        // Measure.
        case .system: await system?.refresh?()
        // Fetch, if the report is old.
        case .weather: await weather?.refresh?()
        // Nothing to do.
        default: break
        }
    }

    /// Notes one kind as on or off screen.
    /// - Parameters:
    ///   - kind: Which kind.
    ///   - isShown: Whether it's there.
    private func note(_ kind: GlanceKind, isShown: Bool) {
        // Its slot.
        switch kind {
        // Music.
        case .music: note(\.music, isShown: isShown)
        // Timers.
        case .timers: note(\.timers, isShown: isShown)
        // Events.
        case .events: note(\.events, isShown: isShown)
        // Reminders.
        case .reminders: note(\.reminders, isShown: isShown)
        // Focus.
        case .focus: note(\.focus, isShown: isShown)
        // Weather.
        case .weather: note(\.weather, isShown: isShown)
        // The battery.
        case .battery: note(\.battery, isShown: isShown)
        // Devices.
        case .devices: note(\.devices, isShown: isShown)
        // Load.
        case .system: note(\.system, isShown: isShown)
        // Clocks.
        case .clocks: note(\.clocks, isShown: isShown)
        }
    }
}
