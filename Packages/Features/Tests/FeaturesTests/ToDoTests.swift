// Foundation provides Date, Calendar and UserDefaults.
import Foundation
// NotchKit provides the settings store and context.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import ToDo

/// The To-Do checklist and its clearing rules (CAL-08), with injected dates.
@MainActor
@Suite("To-Do")
struct ToDoTests {
    /// A Gregorian calendar in a fixed zone, so day boundaries don't depend on the test Mac.
    let calendar: Calendar = {
        // Gregorian.
        var calendar = Calendar(identifier: .gregorian)
        // Paris, an hour from UTC in winter.
        calendar.timeZone = TimeZone(identifier: "Europe/Paris") ?? .gmt
        // Hand it back.
        return calendar
    }()

    /// A moment in the test calendar.
    /// - Parameters:
    ///   - day: Day of December 2026.
    ///   - hour: Hour.
    ///   - minute: Minute.
    func date(day: Int, hour: Int, minute: Int = 0) -> Date {
        // Build it from components; the fallback never happens for valid components.
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    /// A throwaway settings store.
    /// - Parameter name: A per-test suffix.
    func makeSettings(_ name: String) -> SettingsStore {
        // A unique suite name.
        let suiteName = "ToDoTests.\(name).\(UUID().uuidString)"
        // Fresh suites always exist; fall back to standard only to avoid a force unwrap.
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        // Start empty.
        defaults.removePersistentDomain(forName: suiteName)
        // Wrap it.
        return SettingsStore(defaults: defaults)
    }

    /// Adds a line and fails the test when it wasn't added.
    /// - Parameters:
    ///   - title: What to do.
    ///   - list: The list to add it to.
    func add(_ title: String, to list: inout ToDoList) throws -> ToDoItem {
        // Add it.
        let item = list.add(title)
        // It must exist.
        return try #require(item)
    }

    /// Adding trims text and skips blanks; ticking, unticking, deleting and moving work by ID.
    @Test func editsTheList() throws {
        // An empty list.
        var list = ToDoList()
        // A blank title adds nothing.
        #expect(list.add("   \n") == nil)
        // Three lines.
        let milk = try add("  Buy milk ", to: &list)
        // The second.
        let call = try add("Call the bank", to: &list)
        // The third.
        let post = try add("Post the letter", to: &list)
        // Trimmed.
        #expect(milk.title == "Buy milk")
        // Tick the first at 9:00.
        list.setDone(true, id: milk.id, at: date(day: 11, hour: 9))
        // It's ticked, with its time.
        #expect(list.items[0].doneAt == date(day: 11, hour: 9))
        // Ticking again keeps the original time.
        list.setDone(true, id: milk.id, at: date(day: 11, hour: 10))
        // Unchanged.
        #expect(list.items[0].doneAt == date(day: 11, hour: 9))
        // Two open.
        #expect(list.openCount == 2)
        // Untick it with toggle.
        list.toggle(id: milk.id, at: date(day: 11, hour: 11))
        // Open again, with no time.
        #expect(list.items[0].doneAt == nil)
        // Move the last line to the top.
        list.move(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        // New order.
        #expect(list.items.map(\.id) == [post.id, milk.id, call.id])
        // A stale drag past the end is ignored.
        list.move(fromOffsets: IndexSet(integer: 7), toOffset: 0)
        // Same order.
        #expect(list.items.map(\.id) == [post.id, milk.id, call.id])
        // Delete the middle line.
        list.delete(id: milk.id)
        // Gone.
        #expect(list.items.map(\.id) == [post.id, call.id])
    }

    /// The list survives a JSON round trip; bad text reads as an empty list.
    @Test func savesAsJSON() throws {
        // A list with one ticked line.
        var list = ToDoList()
        // Add a line.
        let item = try add("Water the plants", to: &list)
        // Tick it.
        list.setDone(true, id: item.id, at: date(day: 11, hour: 8))
        // Round trip.
        #expect(ToDoList(json: list.json) == list)
        // Garbage gives an empty list.
        #expect(ToDoList(json: "not json").items.isEmpty)
        // So does nothing.
        #expect(ToDoList(json: "").items.isEmpty)
    }

    /// "After an hour" clears a ticked line sixty minutes after ticking, not before.
    @Test func clearsAfterAnHour() throws {
        // A list with one ticked and one open line.
        var list = ToDoList()
        // The ticked one.
        let done = try add("Done", to: &list)
        // The open one.
        list.add("Open")
        // Ticked at 9:30.
        list.setDone(true, id: done.id, at: date(day: 11, hour: 9, minute: 30))
        // At 10:29 it stays.
        #expect(list.clear(at: date(day: 11, hour: 10, minute: 29), rule: .afterAnHour, calendar: calendar) == 0)
        // The next clearing is 10:30.
        #expect(
            list.nextClearing(after: date(day: 11, hour: 10), rule: .afterAnHour, calendar: calendar)
                == date(day: 11, hour: 10, minute: 30))
        // At 10:30 it goes.
        #expect(list.clear(at: date(day: 11, hour: 10, minute: 30), rule: .afterAnHour, calendar: calendar) == 1)
        // Only the open line is left.
        #expect(list.items.map(\.title) == ["Open"])
        // Nothing else will clear.
        #expect(list.nextClearing(after: date(day: 11, hour: 11), rule: .afterAnHour, calendar: calendar) == nil)
    }

    /// "Next day" clears at the first midnight after ticking, in the calendar's own time zone.
    @Test func clearsAtTheStartOfTheNextDay() throws {
        // A list with one line.
        var list = ToDoList()
        // The line.
        let item = try add("Late task", to: &list)
        // Ticked at 23:50 on the 11th.
        list.setDone(true, id: item.id, at: date(day: 11, hour: 23, minute: 50))
        // The next clearing is midnight starting the 12th.
        #expect(
            list.nextClearing(after: date(day: 11, hour: 23, minute: 55), rule: .nextDay, calendar: calendar)
                == date(day: 12, hour: 0))
        // At 23:59 it stays.
        #expect(list.clear(at: date(day: 11, hour: 23, minute: 59), rule: .nextDay, calendar: calendar) == 0)
        // At 00:00 it goes.
        #expect(list.clear(at: date(day: 12, hour: 0), rule: .nextDay, calendar: calendar) == 1)
        // Empty.
        #expect(list.items.isEmpty)
    }

    /// "Never" keeps ticked lines however long it's been, and sets no timer.
    @Test func neverClears() throws {
        // A list with one line.
        var list = ToDoList()
        // The line.
        let item = try add("Keep me", to: &list)
        // Ticked long ago.
        list.setDone(true, id: item.id, at: date(day: 1, hour: 9))
        // Nothing clears.
        #expect(list.clear(at: date(day: 31, hour: 9), rule: .never, calendar: calendar) == 0)
        // No timer needed.
        #expect(list.nextClearing(after: date(day: 1, hour: 10), rule: .never, calendar: calendar) == nil)
        // Removing ticked lines by hand still works.
        #expect(list.removeTicked() == 1)
    }

    /// The next clearing is the earliest one still ahead, never one already past.
    @Test func picksTheEarliestFutureClearing() throws {
        // A list with two ticked lines.
        var list = ToDoList()
        // The first.
        let first = try add("First", to: &list)
        // The second.
        let second = try add("Second", to: &list)
        // Ticked at 8:00.
        list.setDone(true, id: first.id, at: date(day: 11, hour: 8))
        // Ticked at 9:15.
        list.setDone(true, id: second.id, at: date(day: 11, hour: 9, minute: 15))
        // At 8:30 the first (9:00) comes next.
        #expect(
            list.nextClearing(after: date(day: 11, hour: 8, minute: 30), rule: .afterAnHour, calendar: calendar)
                == date(day: 11, hour: 9))
        // At 9:30 the first is past, so the second (10:15) comes next.
        #expect(
            list.nextClearing(after: date(day: 11, hour: 9, minute: 30), rule: .afterAnHour, calendar: calendar)
                == date(day: 11, hour: 10, minute: 15))
    }

    /// The one-shot timer's leeway is 10%, at least a second and at most ten minutes.
    @Test func timerLeeway() {
        // Ten percent of an hour is six minutes.
        #expect(ToDoClearingSchedule.leeway(for: 3600) == 360)
        // A day would be 2.4 hours; capped at ten minutes.
        #expect(ToDoClearingSchedule.leeway(for: 86_400) == 600)
        // Short waits still get a second.
        #expect(ToDoClearingSchedule.leeway(for: 2) == 1)
    }

    /// The model saves every change and sweeps with the rule from Settings.
    @Test func modelSavesAndSweeps() throws {
        // A fresh store.
        let settings = makeSettings("model")
        // Clear after an hour.
        settings[ToDoSettings.clearing] = .afterAnHour
        // The model under test.
        let model = ToDoModel(settings: settings, calendar: calendar)
        // Counts change callbacks.
        var changes = 0
        // Count them.
        model.onChange = { changes += 1 }
        // Type and add.
        model.draft = "Book flights"
        // Add it.
        model.addDraft()
        // The field empties.
        #expect(model.draft.isEmpty)
        // The line is saved.
        #expect(ToDoList(json: settings[ToDoSettings.items]).items.map(\.title) == ["Book flights"])
        // The line's ID.
        let id = try #require(model.list.items.first?.id)
        // Tick it at 9:00.
        model.toggle(id, now: date(day: 11, hour: 9))
        // Two saves so far.
        #expect(changes == 2)
        // The timer would be set for 10:00.
        #expect(model.nextClearing(after: date(day: 11, hour: 9)) == date(day: 11, hour: 10))
        // Sweeping too early changes nothing and saves nothing.
        model.sweep(now: date(day: 11, hour: 9, minute: 59))
        // Still two.
        #expect(changes == 2)
        // Sweeping on time clears it.
        model.sweep(now: date(day: 11, hour: 10))
        // Gone, and saved.
        #expect(model.list.items.isEmpty && ToDoList(json: settings[ToDoSettings.items]).items.isEmpty)
    }

    /// The model picks up a list changed from Settings, but not its own writes.
    @Test func modelReloadsOutsideChanges() throws {
        // A fresh store.
        let settings = makeSettings("reload")
        // The model under test.
        let model = ToDoModel(settings: settings, calendar: calendar)
        // Counts change callbacks.
        var changes = 0
        // Count them.
        model.onChange = { changes += 1 }
        // A list written from outside.
        var outside = ToDoList()
        // One line.
        outside.add("From settings")
        // Write it.
        settings[ToDoSettings.items] = outside.json
        // Reload.
        model.reloadIfChanged()
        // Picked up.
        #expect(model.list.items.map(\.title) == ["From settings"])
        // One callback.
        #expect(changes == 1)
        // Reloading again with nothing new does nothing.
        model.reloadIfChanged()
        // Still one.
        #expect(changes == 1)
    }

    /// Starting adds a tab and a Home card that shows by default; stopping removes both.
    @Test func addsTabAndCard() async throws {
        // An empty tab bar.
        let tabs = TabRegistry()
        // An empty card registry.
        let cards = HomeCardRegistry()
        // The feature's context.
        let context = FeatureContext(
            featureID: ToDoFeature.id, settings: makeSettings("feature"), permissions: PermissionsCenter(), tabs: tabs,
            homeCards: cards)
        // The feature.
        let feature = ToDoFeature(context: context)
        // Start it.
        try await feature.start()
        // The tab is there.
        #expect(tabs.tabs.map(\.id) == [ToDoFeature.tabID])
        // The card is there and on Home by default.
        #expect(cards.card(id: ToDoFeature.cardID)?.showsByDefault == true)
        // Stop it.
        await feature.stop()
        // Both gone.
        #expect(tabs.tabs.isEmpty && cards.cards.isEmpty)
        // Nothing held.
        #expect(context.resources.isEmpty)
    }

    /// A ticked line arms exactly one one-shot timer; unticking it disarms it.
    @Test func armsOneTimer() async throws {
        // A fresh store, clearing after an hour.
        let settings = makeSettings("timer")
        // After an hour.
        settings[ToDoSettings.clearing] = .afterAnHour
        // A saved list with one open line.
        var saved = ToDoList()
        // The line.
        let item = try add("Tick me", to: &saved)
        // Save it.
        settings[ToDoSettings.items] = saved.json
        // The feature's context.
        let context = FeatureContext(
            featureID: ToDoFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry())
        // The feature.
        let feature = ToDoFeature(context: context)
        // Start it.
        try await feature.start()
        // Nothing ticked: no timer.
        #expect(context.resources.count(of: .timer) == 0)
        // Tick it now through Settings, as an outside change.
        saved.setDone(true, id: item.id, at: Date())
        // Save it.
        settings[ToDoSettings.items] = saved.json
        // One timer.
        #expect(context.resources.count(of: .timer) == 1)
        // Untick it.
        saved.setDone(false, id: item.id, at: Date())
        // Save it.
        settings[ToDoSettings.items] = saved.json
        // No timer.
        #expect(context.resources.count(of: .timer) == 0)
        // Stop it.
        await feature.stop()
    }
}
