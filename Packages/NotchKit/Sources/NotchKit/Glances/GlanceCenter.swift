// Foundation provides UUID.
import Foundation
// Observation provides the @Observable macro.
import Observation

/// Something a running feature lets others show: what's playing, the weather, the next event.
///
/// `read` runs inside the view that shows it, so the view updates exactly when the feature's own model
/// changes and nothing has to be sent around.
public struct GlanceSource<Value> {
    /// The value now, or nil when there's nothing to show (nothing playing, no Focus on).
    public let read: @MainActor () -> Value?
    /// Told when the first view that shows it appears (true) and the last one goes (false), for features
    /// that keep their data fresh only while it's looked at.
    public let onVisibility: @MainActor (Bool) -> Void
    /// Takes a new reading, for data that's measured rather than announced; nil when there's no need.
    public let refresh: (@MainActor () async -> Void)?

    /// Creates a source.
    /// - Parameters:
    ///   - read: The value now.
    ///   - onVisibility: Told when somebody starts and stops looking.
    ///   - refresh: Takes a new reading.
    public init(
        read: @escaping @MainActor () -> Value?, onVisibility: @escaping @MainActor (Bool) -> Void = { _ in },
        refresh: (@MainActor () async -> Void)? = nil
    ) {
        // The value.
        self.read = read
        // The looks.
        self.onVisibility = onVisibility
        // The readings.
        self.refresh = refresh
    }
}

/// What running features let the lock screen, the desktop widgets and the pet show.
///
/// A feature that's off offers nothing, so nothing of it is read: widgets don't switch features on by
/// themselves. Each place has one owner, the feature whose data it is.
@MainActor
@Observable
public final class GlanceCenter {
    /// What's playing.
    public var music: GlanceSource<MusicGlance>?
    /// The timers, the one that matters most first.
    public var timers: GlanceSource<[TimerGlance]>?
    /// The next events.
    public var events: GlanceSource<[EventGlance]>?
    /// The reminders to do.
    public var reminders: GlanceSource<[ReminderGlance]>?
    /// The Focus that's on.
    public var focus: GlanceSource<FocusGlance>?
    /// The weather.
    public var weather: GlanceSource<WeatherGlance>?
    /// The Mac's battery.
    public var battery: GlanceSource<BatteryGlance>?
    /// Other devices' batteries.
    public var devices: GlanceSource<[DeviceGlance]>?
    /// How busy the Mac is.
    public var system: GlanceSource<SystemGlance>?
    /// The cities' clocks.
    public var clocks: GlanceSource<[ClockGlance]>?

    /// Whether somebody shows song words, so the music feature looks them up even when its own views
    /// don't show them.
    public private(set) var wantsLyrics = false
    /// Who wants them.
    @ObservationIgnored private var lyricRequests: Set<UUID> = []
    /// How many views show each place.
    @ObservationIgnored private var viewers: [AnyKeyPath: Int] = [:]

    /// Creates an empty center.
    public init() {}

    /// Asks for song words until the subscription is cancelled.
    /// - Returns: The subscription; own it in the feature's ledger.
    public func requestLyrics() -> ChangeSubscription {
        // A unique ID for this request.
        let id = UUID()
        // Remembered.
        lyricRequests.insert(id)
        // Wanted from now on.
        if !wantsLyrics { wantsLyrics = true }
        // Cancelling removes exactly this one.
        return ChangeSubscription { [weak self] in
            // Gone.
            self?.lyricRequests.remove(id)
            // The last one.
            if self?.lyricRequests.isEmpty == true { self?.wantsLyrics = false }
        }
    }

    /// Notes that a view shows a place, or stops showing it. The feature hears of the first and the last.
    /// - Parameters:
    ///   - slot: The place.
    ///   - isShown: Whether a view starts showing it.
    public func note<Value>(_ slot: KeyPath<GlanceCenter, GlanceSource<Value>?>, isShown: Bool) {
        // How many there were.
        let before = viewers[slot] ?? 0
        // How many there are.
        let now = max(0, before + (isShown ? 1 : -1))
        // Kept.
        viewers[slot] = now
        // Only the first and the last matter.
        if (before == 0) != (now == 0) { self[keyPath: slot]?.onVisibility(now > 0) }
    }

    /// Whether a view shows a place now; a feature that starts while its place is already on screen asks.
    /// - Parameter slot: The place.
    public func isShown<Value>(_ slot: KeyPath<GlanceCenter, GlanceSource<Value>?>) -> Bool {
        // At least one.
        (viewers[slot] ?? 0) > 0
    }
}

extension FeatureContext {
    /// Lets widgets and the lock screen show some of this feature's data until the feature stops.
    /// - Parameters:
    ///   - slot: The place it belongs in.
    ///   - source: How to read it.
    /// - Returns: The token; releasing it takes the data back.
    @discardableResult
    public func offerGlance<Value>(
        _ slot: ReferenceWritableKeyPath<GlanceCenter, GlanceSource<Value>?>, _ source: GlanceSource<Value>
    ) -> ResourceLedger.Token {
        // In its place.
        glances[keyPath: slot] = source
        // Somebody was already waiting for it.
        if glances.isShown(slot) { source.onVisibility(true) }
        // Taken back with the feature.
        return resources.track(.registration) { [glances] in glances[keyPath: slot] = nil }
    }
}
