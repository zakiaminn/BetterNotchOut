// AppKit provides workspace and screen notifications.
import AppKit
// EventKit provides the change notification.
import EventKit
// NotchKit provides the Feature protocol, tabs, cards, activities and settings.
import NotchKit
// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// Calendars on the island: a week agenda with Join buttons and due reminders (CAL-01), adding and
/// changing one-off events (CAL-02), macOS, .ics and CalDAV sources (CAL-03), a countdown on the
/// closed island (CAL-04), a full-screen alert on every display (CAL-05) and a menu bar calendar
/// (CAL-06), plus the Up Next and month cards on Home (HOME-02).
///
/// Nothing polls: macOS's calendars announce their changes, and one timer goes off at the next
/// moment anything shown changes. Remote sources are fetched every 30 minutes, and only when the
/// user added one.
@MainActor
final class CalendarFeature: Feature {
    /// Stable key; also names its on/off setting `feature.calendar.enabled`.
    static let id: FeatureID = "calendar"
    /// Its place in Settings.
    static let group: FeatureGroup = .calendar
    /// Shown in Settings.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Calendar", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "Your week with one-click Join, a countdown before meetings and an alert you can't miss.",
            bundle: .texts)
    }
    /// On for a fresh install: Up Next is one of Home's default cards. It asks for nothing until
    /// the user clicks Allow Access.
    static var isEnabledByDefault: Bool {
        // On.
        true
    }

    /// The tab's ID.
    static let tabID = "calendar"
    /// The countdown activity's ID.
    static let activityID = "calendar.upcoming"
    /// The hover view's size.
    static let expandedSize = CGSize(width: 400, height: 62)
    /// The Join-next shortcut's key.
    static let joinShortcut = "calendar.joinNext"
    /// The open-next shortcut's key.
    static let openShortcut = "calendar.openNext"
    /// The running feature's model, for its Settings page (calendar lists, the default calendar).
    private(set) static var liveModel: CalendarModel?
    /// The alert shown by Settings' Preview button, kept while it's up.
    private static var previewAlert: MeetingAlertController?
    /// The ledger the preview's panels belong to.
    private static let previewResources = ResourceLedger()

    /// The services the registry gave us.
    private let context: FeatureContext
    /// What the views show.
    private let model: CalendarModel
    /// The full-screen alert.
    private let alert: MeetingAlertController
    /// The menu bar calendar.
    private let menuBar: MenuBarCalendar
    /// The event the island shows, to skip re-posting the same one.
    private(set) var postedEvent: CalendarEvent?
    /// The timer for the next change.
    private var changeToken: ResourceLedger.Token?
    /// The remote refresh timer, while there are remote sources.
    private var remoteToken: ResourceLedger.Token?
    /// The menu bar's minute timer, while the item shows.
    private var menuToken: ResourceLedger.Token?

    /// Builds the model and controllers; nothing runs until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // macOS's calendars, the network sources and the Keychain.
        self.init(
            context: context,
            model: CalendarModel(
                store: SystemCalendarStore(),
                remote: RemoteCalendars(http: URLSessionFetcher(), secrets: KeychainStore()),
                settings: context.settings))
    }

    /// Builds the controllers around a model; tests hand in one with made-up calendars.
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - model: What the views show.
    init(context: FeatureContext, model: CalendarModel) {
        // Keep the services.
        self.context = context
        // Keep the model.
        self.model = model
        // The alert.
        alert = MeetingAlertController(resources: context.resources, settings: context.settings)
        // The menu bar item.
        menuBar = MenuBarCalendar(model: model, settings: context.settings, resources: context.resources)
    }

    /// Adds the tab and cards, starts listening for changes and reads the calendars.
    func start() async throws {
        // Calendars and Reminders show on the Permissions page and can be asked for.
        context.permissions.register(.calendars)
        // Reminders too.
        context.permissions.register(.reminders)
        // Settings can reach the model.
        Self.liveModel = model
        // The tab.
        addTab()
        // The cards.
        addCards()
        // Changes from macOS, the clock and the displays.
        observeSystem()
        // Changes from Settings.
        observeSettings()
        // Shortcuts.
        context.onShortcut(Self.joinShortcut) { [weak self] in
            // Join the next meeting.
            self?.joinNext()
        }
        // Open the next event.
        context.onShortcut(Self.openShortcut) { [weak self] in
            // The next event, in Calendar.
            if let event = self?.model.nextEvents().first { CalendarActions.open(event) }
        }
        // The remote timer, when there are sources.
        updateRemoteTimer()
        // First read, in the background.
        refresh(remote: true)
        // Note the start.
        context.logger.info("calendar started")
        // The lock screen and the desktop widgets can show the next events.
        context.offerGlance(
            \.events,
            GlanceSource(read: { [model] in
                // The next few, with their calendars' colors.
                model.upNext(limit: 8).map { event in
                    // Without places, notes or links.
                    EventGlance(
                        id: event.id, title: event.title, start: event.start, end: event.end,
                        color: event.colorHex.flatMap(RGBAColor.init(hex:)))
                }
            }))
    }

    /// Removes the tab, cards, activity, alert, menu item and every timer.
    func stop() async {
        // Everything held.
        context.resources.releaseAll()
        // The timers' tokens are gone with it.
        changeToken = nil
        // The remote timer too.
        remoteToken = nil
        // And the menu timer.
        menuToken = nil
        // Nothing on the island.
        postedEvent = nil
        // The alert's state.
        alert.hide()
        // Settings can't reach a stopped model.
        Self.liveModel = nil
        // No activity tab any more.
        context.clearActivityTab(Self.tabID)
        // Note the stop.
        context.logger.info("calendar stopped")
    }

    // MARK: Setup

    /// Adds the Calendar tab.
    private func addTab() {
        // Shorthand.
        let settings = context.settings
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Calendar", bundle: .texts), systemImage: "calendar",
                order: 20, preferredHeight: 220
            ) { [model, weak self] in
                // The agenda.
                CalendarTabView(
                    model: model, days: settings[CalendarSettings.agendaDays],
                    onRequestAccess: { self?.requestAccess() },
                    onOpenSettings: { self?.context.permissions.openSystemSettings(for: .calendars) },
                    onRefresh: { self?.refresh(remote: true) })
            })
    }

    /// Offers the Up Next and month cards to Home.
    private func addCards() {
        // The model, captured by the cards.
        let model = model
        // Up Next: one of Home's defaults.
        context.addHomeCard(
            HomeCard(
                id: "calendar.upNext", title: String(localized: "Up Next", bundle: .texts), systemImage: "calendar",
                order: 20, defaultSpan: .wide
            ) { span in
                // The card.
                UpNextCard(model: model, span: span)
            })
        // The month: offered, not shown until the user adds it.
        context.addHomeCard(
            HomeCard(
                id: "calendar.month", title: String(localized: "Calendar Month", bundle: .texts),
                systemImage: "calendar.badge.clock", order: 25, showsByDefault: false, defaultSpan: .large,
                minimumSpan: .large
            ) { _ in
                // The grid.
                MonthGridView(model: model)
            })
    }

    /// Listens for changes from macOS, the clock, waking and the displays.
    private func observeSystem() {
        // Shorthand.
        let resources = context.resources
        // macOS's calendars or reminders changed (any account, any app).
        resources.observe(.EKEventStoreChanged) { [weak self] in
            // Re-read them.
            self?.refresh(remote: false)
        }
        // The Mac woke: everything may be stale.
        resources.observe(NSWorkspace.didWakeNotification, in: NSWorkspace.shared.notificationCenter) { [weak self] in
            // Re-read everything.
            self?.refresh(remote: true)
        }
        // A new day began.
        resources.observe(.NSCalendarDayChanged) { [weak self] in
            // Re-read for the new window.
            self?.refresh(remote: false)
        }
        // The time zone changed.
        resources.observe(.NSSystemTimeZoneDidChange) { [weak self] in
            // Days start at a different moment now.
            self?.model.calendar = .current
            // Re-read.
            self?.refresh(remote: false)
        }
        // The clock was set.
        resources.observe(.NSSystemClockDidChange) { [weak self] in
            // Re-evaluate every countdown.
            self?.refresh(remote: false)
        }
        // Displays came or went: the alert must cover them all.
        resources.observe(NSApplication.didChangeScreenParametersNotification) { [weak self] in
            // Rebuild the alert's panels.
            self?.alert.displaysChanged()
        }
        // Access granted or taken away.
        resources.own(
            context.permissions.onChange { [weak self] in
                // Re-read macOS's calendars.
                self?.refresh(remote: false)
            })
    }

    /// Reacts to Settings.
    private func observeSettings() {
        // What changes only what's shown.
        for key in [CalendarSettings.islandEnabled, CalendarSettings.alertEnabled, CalendarSettings.alertOnlyWithLink] {
            // Re-evaluate.
            context.onSettingChange(key) { [weak self] _ in self?.evaluate() }
        }
        // The numbers.
        for key in [CalendarSettings.islandLeadMinutes, CalendarSettings.alertMinutesBefore] {
            // Re-evaluate.
            context.onSettingChange(key) { [weak self] _ in self?.evaluate() }
        }
        // When the island lets go.
        context.onSettingChange(CalendarSettings.islandEnd) { [weak self] _ in self?.evaluate() }
        // Hidden calendars and declined events change the list.
        context.onSettingChange(CalendarSettings.hiddenCalendars) { [weak self] _ in self?.rebuild() }
        // Declined events.
        context.onSettingChange(CalendarSettings.showDeclined) { [weak self] _ in self?.rebuild() }
        // Reminders on or off.
        context.onSettingChange(CalendarSettings.showReminders) { [weak self] _ in self?.refresh(remote: false) }
        // Sources added or removed.
        for key in [CalendarSettings.subscriptions, CalendarSettings.caldavAccounts] {
            // Fetch them and start or stop the timer.
            context.onSettingChange(key) { [weak self] _ in
                // The timer.
                self?.updateRemoteTimer()
                // Fetch.
                self?.refresh(remote: true)
            }
        }
        // The menu bar item.
        context.onSettingChange(CalendarSettings.menuBarEnabled) { [weak self] _ in self?.updateMenuBar() }
        // Its style.
        context.onSettingChange(CalendarSettings.menuBarStyle) { [weak self] _ in self?.updateMenuBar() }
    }

    // MARK: Refreshing

    /// Re-reads the sources in the background, then updates what's shown.
    /// - Parameter remote: Whether to fetch the .ics and CalDAV sources too.
    private func refresh(remote: Bool) {
        // A task owned by the ledger, cancelled on stop.
        context.resources.task { [weak self, model] in
            // macOS's calendars.
            await model.refreshSystem()
            // Stopped meanwhile.
            guard !Task.isCancelled else { return }
            // Show them right away.
            self?.evaluate()
            // The network sources, when asked.
            guard remote else { return }
            // Fetch (does nothing without sources).
            await model.refreshRemote()
            // Stopped meanwhile.
            guard !Task.isCancelled else { return }
            // Show them.
            self?.evaluate()
        }
    }

    /// Re-filters without re-reading, then updates what's shown.
    private func rebuild() {
        // Filter.
        model.rebuild()
        // Show.
        evaluate()
    }

    /// Runs the 30-minute remote refresh only while there are remote sources (no network otherwise).
    private func updateRemoteTimer() {
        // Wanted.
        let wanted = model.hasRemoteSources
        // Already right.
        guard wanted != (remoteToken != nil) else { return }
        // Start or stop.
        if wanted {
            // Every 30 minutes, with the usual leeway.
            remoteToken = context.resources.repeating(every: CalendarSettings.remoteRefreshInterval) { [weak self] in
                // Fetch.
                self?.refresh(remote: true)
            }
        } else if let remoteToken {
            // Stop it.
            context.resources.release(remoteToken)
            // Forget it.
            self.remoteToken = nil
        }
    }

    // MARK: What's shown

    /// Updates the island, the alert and the menu bar for the current moment, then sets the timer
    /// for the next change.
    private func evaluate() {
        // Forget what was dismissed and is over now.
        model.tidyDismissed()
        // The countdown.
        updateIsland()
        // The alert.
        updateAlert()
        // The menu bar.
        updateMenuBar()
        // The next change.
        scheduleNextChange()
    }

    /// Posts, updates or takes down the countdown on the closed island (CAL-04).
    private func updateIsland() {
        // The event to show, if any.
        let event = model.islandEvent()
        // Unchanged.
        guard event != postedEvent else { return }
        // Remember it.
        postedEvent = event
        // Nothing to show.
        guard let event else {
            // Take it down.
            context.hideActivity(id: Self.activityID)
            // No activity tab.
            context.clearActivityTab(Self.tabID)
            // Done.
            return
        }
        // The activity.
        let activity = LiveActivity(
            id: Self.activityID, priority: .meetingCountdown, tabID: Self.tabID,
            accent: event.colorHex.flatMap { RGBAColor(hex: $0) }, wingWidth: 110, expandedSize: Self.expandedSize,
            leading: { MeetingLeadingWing(event: event) },
            trailing: { MeetingTrailingWing(event: event) },
            minimal: { MeetingMinimal(event: event) },
            expanded: {
                // Join or dismiss on hover.
                AnyView(
                    MeetingExpandedView(event: event) { [weak self] in
                        // Let go of it.
                        self?.dismiss(event)
                    })
            })
        // Post it.
        context.showActivity(activity)
        // "Open on current activity" goes to the agenda (CORE-06).
        context.setActivityTab(Self.tabID)
    }

    /// Lets go of an event on the island (joined or dismissed).
    /// - Parameter event: The event.
    func dismiss(_ event: CalendarEvent) {
        // Remember it, also for the next start of the app.
        model.dismiss(event)
        // Update.
        evaluate()
    }

    /// Shows the full-screen alert when one is due, and takes it down when its event ended (CAL-05).
    private func updateAlert() {
        // An alert up for an event that ended goes away.
        if let showing = alert.event, model.now() >= showing.end { alert.hide() }
        // One alert at a time; the next one shows after this one.
        guard !alert.isShowing, let event = model.dueAlerts().first else { return }
        // Never again for this event.
        model.alertedIDs.insert(event.id)
        // Take over every display.
        alert.show(event) { [weak self] event, joined in
            // Joining also lets go of the island's countdown.
            if joined { self?.dismiss(event) } else { self?.evaluate() }
        }
        // Logged without the title.
        context.logger.info("meeting alert shown")
    }

    /// Adds, updates or removes the menu bar item (CAL-06).
    private func updateMenuBar() {
        // Wanted.
        let wanted = context.settings[CalendarSettings.menuBarEnabled]
        // Add or remove.
        if wanted {
            // Add (once) and refresh.
            menuBar.install()
            // Refresh the title.
            menuBar.refresh()
            // A minute timer for its countdown, only while it shows.
            if menuToken == nil {
                // Every minute, with the usual leeway.
                menuToken = context.resources.repeating(every: 60) { [weak self] in
                    // New title.
                    self?.menuBar.refresh()
                }
            }
        } else {
            // Remove.
            menuBar.remove()
            // Its timer too.
            if let menuToken { context.resources.release(menuToken) }
            // Forget it.
            menuToken = nil
        }
    }

    /// Sets one timer for the next moment anything shown changes.
    private func scheduleNextChange() {
        // Drop the old one.
        if let changeToken { context.resources.release(changeToken) }
        // Forget it.
        changeToken = nil
        // The next moment.
        guard let date = model.nextChange() else { return }
        // How long until then.
        let wait = max(date.timeIntervalSinceNow, 1)
        // A one-shot timer.
        let timer = Timer(fire: Date(timeIntervalSinceNow: wait), interval: 0, repeats: false) { [weak self] _ in
            // Timers on the main run loop fire on the main thread.
            MainActor.assumeIsolated {
                // Update everything (which sets the next timer).
                self?.evaluate()
            }
        }
        // Deadlines need to be near exact: 10% of the wait, at most five seconds.
        timer.tolerance = min(wait * 0.1, 5)
        // On the main run loop in common modes, so it fires while menus track.
        RunLoop.main.add(timer, forMode: .common)
        // Invalidating is the release.
        changeToken = context.resources.track(.timer) {
            // Stop it.
            timer.invalidate()
        }
    }

    // MARK: Actions

    /// Asks macOS for Calendar access (and Reminders, when shown), then re-reads.
    private func requestAccess() {
        // A task owned by the ledger.
        context.resources.task { [weak self] in
            // The permissions center.
            guard let permissions = self?.context.permissions else { return }
            // Calendars.
            await permissions.request(.calendars)
            // Reminders, when they're shown inline.
            if self?.context.settings[CalendarSettings.showReminders] == true {
                // Ask.
                await permissions.request(.reminders)
            }
            // Re-read everything.
            self?.refresh(remote: false)
        }
    }

    /// Joins the next meeting with a link: the one on the island, else the next one coming up.
    private func joinNext() {
        // Nothing to join.
        guard let event = model.eventToJoin() else { return }
        // Join.
        CalendarActions.join(event)
        // Let go of it on the island.
        dismiss(event)
    }

    /// Shows the alert with a sample meeting, for Settings' Preview button.
    /// - Parameter settings: Typed preferences.
    static func previewAlert(settings: SettingsStore) {
        // A sample meeting a minute away.
        let start = Date().addingTimeInterval(60)
        // With a sample link (Join does nothing in a preview).
        let link = URL(string: "https://zoom.us/j/1234567890").map { MeetingLink(service: .zoom, url: $0) }
        // The event.
        let sample = CalendarEvent(
            id: "preview", title: String(localized: "Design review", bundle: .texts), start: start,
            end: start.addingTimeInterval(1_800), isAllDay: false,
            location: String(localized: "Room 4", bundle: .texts), notes: nil, url: nil, calendarID: "preview",
            calendarTitle: String(localized: "Work", bundle: .texts), colorHex: "#5E9BFF", source: .system,
            systemIdentifier: nil, isEditable: false, isDeclined: false, meetingLink: link)
        // One controller for previews.
        let controller =
            previewAlert ?? MeetingAlertController(resources: previewResources, settings: settings)
        // Keep it.
        previewAlert = controller
        // Show it.
        controller.show(sample, isPreview: true) { _, _ in }
    }
}
