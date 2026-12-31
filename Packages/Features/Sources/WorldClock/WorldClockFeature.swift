// AppKit provides NSWorkspace for wake notifications.
import AppKit
// NotchKit provides the Feature protocol, Home cards and status items.
import NotchKit
// SwiftUI provides the card's view.
import SwiftUI

/// Times in other cities (CAL-10): a Home card with up to four cities and, if the user wants, one
/// city's time beside the notch (the pill clock). Off by default.
///
/// The card redraws once a minute through `TimelineView`, only while Home shows. The pill clock
/// wakes once a minute from a one-shot timer aimed at the next minute boundary, only while it's
/// switched on. Time zone and clock changes redraw both at once.
@MainActor
final class WorldClockFeature: Feature {
    /// Stable key; also names its on/off setting `feature.worldclock.enabled`.
    static let id: FeatureID = "worldclock"
    /// Its place in Settings.
    static let group: FeatureGroup = .calendar
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "World Clock", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "The time in other cities on a Home card and, if you like, beside the notch.", bundle: .texts)
    }

    /// The Home card's ID.
    static let cardID = "worldclock.card"
    /// The pill clock's status item ID.
    static let pillID = "worldclock.pill"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// What the card shares with the feature.
    private let model = WorldClockModel()
    /// The ledger token of the posted pill clock, if it's showing.
    private var pillToken: ResourceLedger.Token?
    /// The ledger token of the pending one-shot timer, if one is set.
    private var timerToken: ResourceLedger.Token?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    init(context: FeatureContext) {
        // Keep it.
        self.context = context
    }

    /// Adds the card, watches the clock and shows the pill clock when it's switched on.
    func start() async throws {
        // A fresh count for each start.
        model.revision = 0
        // The model and settings, captured by the card.
        let model = model
        // Typed preferences.
        let settings = context.settings
        // The card, removed automatically on stop.
        context.addHomeCard(
            HomeCard(
                id: Self.cardID, title: String(localized: "World Clock", bundle: .texts), systemImage: "globe",
                order: 40, defaultSpan: .wide, minimumSpan: .small, maximumSpan: HomeCardSpan(columns: 4, rows: 2)
            ) { span in
                // The cities that fit the card's size.
                WorldClockCardView(model: model, settings: settings, span: span)
            })
        // The Mac moved to another time zone.
        context.resources.observe(.NSSystemTimeZoneDidChange) { [weak self] in
            // Redraw everything.
            self?.clockChanged()
        }
        // The user or the network set the clock.
        context.resources.observe(.NSSystemClockDidChange) { [weak self] in
            // Redraw everything.
            self?.clockChanged()
        }
        // A timer can't fire during sleep, so set it again after waking.
        context.resources.observe(NSWorkspace.didWakeNotification, in: NSWorkspace.shared.notificationCenter) {
            [weak self] in
            // Redraw everything.
            self?.clockChanged()
        }
        // The pill clock switched on or off.
        context.onSettingChange(WorldClockSettings.pillClock) { [weak self] _ in
            // Show, hide or refresh it.
            self?.updatePill()
        }
        // Another city chosen for the pill.
        context.onSettingChange(WorldClockSettings.pillCity) { [weak self] _ in
            // Refresh it.
            self?.updatePill()
        }
        // Cities added, removed or reordered (the pill may follow the first one).
        context.onSettingChange(WorldClockSettings.cities) { [weak self] _ in
            // Refresh it.
            self?.updatePill()
        }
        // 12- or 24-hour time changed in Settings → Look.
        context.onSettingChange(AppearanceSettings.clockHourCycle) { [weak self] _ in
            // Refresh it.
            self?.updatePill()
        }
        // Show the pill clock if it's switched on.
        updatePill()
        // Note the start.
        context.logger.info("world clock started")
        // The desktop widgets can show the same cities.
        context.offerGlance(
            \.clocks,
            GlanceSource(read: {
                // Cities whose time zone this macOS knows.
                WorldCityList.decode(settings[WorldClockSettings.cities]).compactMap { city in
                    // Its clock.
                    city.timeZone.map { ClockGlance(id: city.id, name: city.name, timeZone: $0) }
                }
            }))
    }

    /// Removes the card, the pill clock, the timer and the observers.
    func stop() async {
        // Everything start() and the pill acquired, newest first.
        context.resources.releaseAll()
        // The pill went with it.
        pillToken = nil
        // And its timer.
        timerToken = nil
        // Note the stop.
        context.logger.info("world clock stopped")
    }

    /// Redraws the card and the pill after a time zone, clock or wake change.
    private func clockChanged() {
        // Make sure Foundation reads the new system zone.
        NSTimeZone.resetSystemTimeZone()
        // The card redraws.
        model.revision &+= 1
        // The pill shows the right time and aims its timer anew.
        updatePill()
    }

    /// The city the pill shows: the chosen one, else the first; nil without cities.
    private func pillCity() -> WorldCity? {
        // The saved cities.
        let cities = WorldCityList.decode(context.settings[WorldClockSettings.cities])
        // The chosen zone.
        let chosen = context.settings[WorldClockSettings.pillCity]
        // That city, or the first one.
        return cities.first { $0.timeZoneID == chosen } ?? cities.first
    }

    /// Shows the pill clock with the current time and sets the timer for the next minute, or
    /// takes it down when it's off or there's no city.
    private func updatePill() {
        // Any pending timer is replaced.
        cancelTimer()
        // Only when wanted and there's a city macOS still knows.
        guard context.settings[WorldClockSettings.pillClock], let city = pillCity(), let zone = city.timeZone else {
            // Take it down.
            removePill()
            // Nothing to time.
            return
        }
        // The moment shown.
        let now = Date()
        // The time without AM/PM, which wouldn't fit beside the notch.
        let time = WorldClockFormat.time(
            now, in: zone, hourCycle: context.settings[AppearanceSettings.clockHourCycle], showsDayPeriod: false)
        // The item: just the time, on the left of the notch.
        let item = IslandStatusItem(
            id: Self.pillID, badge: time, side: .leading,
            accessibilityLabel: String(localized: "\(city.name): \(time)", bundle: .texts))
        // Already posted: change it in place.
        if pillToken != nil {
            // Same ID, new time.
            context.updateStatus(item)
        } else {
            // Post it; the ledger takes it down on stop.
            pillToken = context.showStatus(item)
        }
        // Wake at the next minute.
        scheduleTick(after: now)
    }

    /// Sets a one-shot timer for just after the next minute boundary. Its tolerance is 10% of the
    /// wait so macOS can batch the wakeup; the time is read when it fires, so a late firing still
    /// shows the right minute and the next wait is measured from then.
    /// - Parameter now: The moment the pill was drawn.
    private func scheduleTick(after now: Date) {
        // Seconds until the next minute.
        let delay = WorldClockFormat.secondsToNextMinute(after: now)
        // A one-shot timer.
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            // Timers on the main run loop fire on the main thread.
            MainActor.assumeIsolated {
                // Redraw and aim the next one.
                self?.tick()
            }
        }
        // At least 10% leeway, so macOS can batch the wakeup.
        timer.tolerance = delay * 0.1
        // Schedule it in common modes, so it also fires while menus track.
        RunLoop.main.add(timer, forMode: .common)
        // Invalidating is the release.
        timerToken = context.resources.track(.timer) {
            // Stop it if it hasn't fired.
            timer.invalidate()
        }
    }

    /// The timer fired: draw the new minute and set the next timer.
    private func tick() {
        // The fired timer no longer counts as held.
        cancelTimer()
        // Draw and aim again.
        updatePill()
    }

    /// Cancels the pending timer, if any.
    private func cancelTimer() {
        // Releasing invalidates it.
        if let timerToken { context.resources.release(timerToken) }
        // Forget it.
        timerToken = nil
    }

    /// Takes the pill clock down, if it's showing.
    private func removePill() {
        // Releasing removes the status item.
        if let pillToken { context.resources.release(pillToken) }
        // Forget it.
        pillToken = nil
    }
}
