// AppKit provides the status item and its menu.
import AppKit
// NotchKit provides the resource ledger.
import NotchKit
// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the month view inside the menu.
import SwiftUI

/// The menu bar calendar: the next meeting and its countdown, or today's date in the icon, with a
/// menu holding a month view and the next few days (CAL-06).
@MainActor
final class MenuBarCalendar: NSObject, NSMenuDelegate {
    /// What to show.
    private let model: CalendarModel
    /// Typed preferences.
    private let settings: SettingsStore
    /// Owns the status item, so stopping the feature removes it.
    private let resources: ResourceLedger
    /// The status item, while shown.
    private var item: NSStatusItem?
    /// Its ledger token.
    private var token: ResourceLedger.Token?

    /// Creates the controller; nothing shows until `install()`.
    /// - Parameters:
    ///   - model: What to show.
    ///   - settings: Typed preferences.
    ///   - resources: The feature's ledger.
    init(model: CalendarModel, settings: SettingsStore, resources: ResourceLedger) {
        // Keep the model.
        self.model = model
        // Keep the settings.
        self.settings = settings
        // Keep the ledger.
        self.resources = resources
    }

    /// Whether the item is in the menu bar.
    var isInstalled: Bool {
        // While held.
        item != nil
    }

    /// Puts the item in the menu bar.
    func install() {
        // Once.
        guard item == nil else { return }
        // A status item as wide as its content.
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Remembered by name so the user's ⌘-drag position sticks.
        item.autosaveName = "BetterNotchOut.calendar"
        // The menu, built when opened.
        let menu = NSMenu()
        // Built on demand.
        menu.delegate = self
        // Attach it.
        item.menu = menu
        // Keep it.
        self.item = item
        // Removing it is the release.
        token = resources.track(.registration) { [weak self] in
            // Out of the menu bar.
            NSStatusBar.system.removeStatusItem(item)
            // Forget it.
            self?.item = nil
            // And the token.
            self?.token = nil
        }
        // Show the current state.
        refresh()
    }

    /// Takes the item out of the menu bar.
    func remove() {
        // Releasing the token removes it.
        if let token { resources.release(token) }
    }

    /// Updates the title and icon for the current moment.
    func refresh() {
        // Only while shown.
        guard let button = item?.button else { return }
        // The chosen style.
        let style = settings[CalendarSettings.menuBarStyle]
        // The moment.
        let now = model.now()
        // The date icon for that style and "both".
        if style != .nextMeeting {
            // "11.calendar" exists for every day of the month.
            let day = model.calendar.component(.day, from: now)
            // The symbol.
            button.image = NSImage(
                systemSymbolName: "\(day).calendar",
                accessibilityDescription: now.formatted(date: .complete, time: .omitted))
        } else {
            // The plain calendar icon, shown when there's no meeting text.
            button.image = NSImage(
                systemSymbolName: "calendar", accessibilityDescription: String(localized: "Calendar", bundle: .module))
        }
        // The meeting text for that style and "both".
        let text =
            style == .dateIcon ? "" : Self.title(for: model.upNext(limit: 1).first, now: now, calendar: model.calendar)
        // The title.
        button.title = text
        // Icon only when there's text in "next meeting" style, so the bar stays compact.
        button.imagePosition = text.isEmpty ? .imageOnly : style == .nextMeeting ? .noImage : .imageLeading
    }

    /// The menu bar text for the next event: "Standup in 5 min", "Standup · 12 min left",
    /// "Review at 14:00" later today, or nothing when there's no more today.
    /// - Parameters:
    ///   - event: The next event, if any.
    ///   - now: The moment.
    ///   - calendar: The calendar, for "today".
    static func title(for event: CalendarEvent?, now: Date, calendar: Calendar) -> String {
        // Nothing next.
        guard let event else { return "" }
        // A short title keeps the menu bar tidy.
        let name = event.title.count > 24 ? String(event.title.prefix(23)) + "…" : event.title
        // Running or within the hour: the countdown.
        if event.isRunning(at: now) || event.start.timeIntervalSince(now) <= 3_600 {
            // "Standup in 5 min" or "Standup · 12 min left".
            let countdown = CalendarFormatting.countdown(to: event, now: now)
            // Joined.
            return event.isRunning(at: now) ? "\(name) · \(countdown)" : "\(name) \(countdown)"
        }
        // Later today: the time.
        if calendar.isDate(event.start, inSameDayAs: now) {
            // "Review at 14:00".
            let time = CalendarFormatting.startTime(of: event)
            // Joined.
            return String(localized: "\(name) at \(time)", bundle: .module)
        }
        // Not today.
        return ""
    }

    /// Rebuilds the menu when it opens: the month, the next days, then the actions.
    /// - Parameter menu: The menu.
    func menuNeedsUpdate(_ menu: NSMenu) {
        // Start over.
        menu.removeAllItems()
        // The month view.
        let monthItem = NSMenuItem()
        // A SwiftUI month grid.
        let month = NSHostingView(
            rootView: MonthGridView(model: model).padding(10).frame(width: 240).environment(
                \.islandTheme, IslandTheme.standard
            ).environment(\.colorScheme, .dark))
        // Its natural size.
        month.frame.size = month.fittingSize
        // In the menu.
        monthItem.view = month
        // Add it.
        menu.addItem(monthItem)
        // A line.
        menu.addItem(.separator())
        // The days to list.
        let days = model.agenda(days: max(settings[CalendarSettings.menuBarDays], 1))
        // The moment.
        let now = model.now()
        // Each day with events.
        for day in days where !(day.allDay.isEmpty && day.timed.isEmpty) {
            // The day's heading.
            menu.addItem(
                NSMenuItem.sectionHeader(
                    title: CalendarFormatting.dayTitle(day.day, calendar: model.calendar, now: now)))
            // Its events.
            for event in day.allDay + day.timed {
                // One item per event.
                menu.addItem(eventItem(event))
                // A Join item under events with a link.
                if let link = event.meetingLink {
                    // "Join on Zoom".
                    let join = NSMenuItem(
                        title: String(localized: "Join on \(link.service.displayName)", bundle: .module),
                        action: #selector(joinEvent(_:)), keyEquivalent: "")
                    // Indented under the event.
                    join.indentationLevel = 1
                    // The event.
                    join.representedObject = EventBox(event)
                    // Handled here.
                    join.target = self
                    // A camera.
                    join.image = NSImage(systemSymbolName: "video.fill", accessibilityDescription: nil)
                    // Add it.
                    menu.addItem(join)
                }
            }
        }
        // Nothing in the coming days.
        if days.allSatisfy({ $0.allDay.isEmpty && $0.timed.isEmpty }) {
            // Say so.
            let empty = NSMenuItem(
                title: String(localized: "No events", bundle: .module), action: nil, keyEquivalent: "")
            // Not clickable.
            empty.isEnabled = false
            // Add it.
            menu.addItem(empty)
        }
        // A line.
        menu.addItem(.separator())
        // Open Calendar.
        let open = NSMenuItem(
            title: String(localized: "Open Calendar", bundle: .module), action: #selector(openCalendar),
            keyEquivalent: "")
        // Handled here.
        open.target = self
        // Add it.
        menu.addItem(open)
    }

    /// A menu item for one event: its time, title and calendar color.
    /// - Parameter event: The event.
    private func eventItem(_ event: CalendarEvent) -> NSMenuItem {
        // "10:00  Standup".
        let item = NSMenuItem(
            title: "\(CalendarFormatting.startTime(of: event))  \(event.title)", action: #selector(openEvent(_:)),
            keyEquivalent: "")
        // The event.
        item.representedObject = EventBox(event)
        // Handled here.
        item.target = self
        // A dot in the calendar's color.
        item.image = Self.dot(event.colorHex)
        // Done.
        return item
    }

    /// A small round image in a calendar's color.
    /// - Parameter hex: The color.
    private static func dot(_ hex: String?) -> NSImage {
        // The color, or gray.
        let color =
            hex.flatMap { RGBAColor(hex: $0) }.map {
                NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: $0.alpha)
            } ?? .systemGray
        // A drawn image.
        return NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            // The color.
            color.setFill()
            // A circle.
            NSBezierPath(ovalIn: rect).fill()
            // Drawn.
            return true
        }
    }

    /// Opens an event from the menu.
    /// - Parameter sender: The menu item.
    @objc private func openEvent(_ sender: NSMenuItem) {
        // The event.
        guard let box = sender.representedObject as? EventBox else { return }
        // In Calendar.
        CalendarActions.open(box.event)
    }

    /// Joins an event from the menu.
    /// - Parameter sender: The menu item.
    @objc private func joinEvent(_ sender: NSMenuItem) {
        // The event.
        guard let box = sender.representedObject as? EventBox else { return }
        // Its meeting.
        CalendarActions.join(box.event)
    }

    /// Opens Calendar.
    @objc private func openCalendar() {
        // Calendar itself.
        CalendarActions.openCalendarApp()
    }
}

/// Carries an event in a menu item's `representedObject`.
final class EventBox: NSObject {
    /// The event.
    let event: CalendarEvent

    /// Wraps an event.
    /// - Parameter event: The event.
    init(_ event: CalendarEvent) {
        // Keep it.
        self.event = event
    }
}
