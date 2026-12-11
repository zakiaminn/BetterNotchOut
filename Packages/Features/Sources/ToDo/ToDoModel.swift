// Foundation provides Date and Calendar.
import Foundation
// NotchKit provides the settings store.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// The checklist the tab and the Home card show, saved in the settings store on every change.
@MainActor
@Observable
final class ToDoModel {
    /// The checklist.
    private(set) var list: ToDoList
    /// The text in the add field.
    var draft = ""

    /// Where the list is saved.
    @ObservationIgnored private let settings: SettingsStore
    /// The calendar that decides where a day starts; tests pass a fixed one.
    @ObservationIgnored let calendar: Calendar
    /// The JSON this model last wrote or read, so its own writes aren't read back as outside changes.
    @ObservationIgnored private var savedJSON: String
    /// Runs after every change to the list, so the feature can move its clearing timer.
    @ObservationIgnored var onChange: (@MainActor () -> Void)?

    /// Loads the saved list.
    /// - Parameters:
    ///   - settings: Where the list is saved.
    ///   - calendar: The calendar that decides where a day starts.
    init(settings: SettingsStore, calendar: Calendar = .current) {
        // Keep the store.
        self.settings = settings
        // Keep the calendar.
        self.calendar = calendar
        // The saved text.
        let json = settings[ToDoSettings.items]
        // Remember it.
        savedJSON = json
        // Decode it.
        list = ToDoList(json: json)
    }

    /// The clearing rule the user chose.
    var rule: ToDoClearing {
        // Read live, so a change in Settings applies at once.
        settings[ToDoSettings.clearing]
    }

    /// Adds the add field's text as a new line and empties the field.
    func addDraft() {
        // Add it; blank text adds nothing.
        guard list.add(draft) != nil else { return }
        // Ready for the next one.
        draft = ""
        // Save and tell the feature.
        save()
    }

    /// Ticks or unticks a line.
    /// - Parameters:
    ///   - id: The line.
    ///   - now: The moment of ticking.
    func toggle(_ id: UUID, now: Date = Date()) {
        // Flip it.
        list.toggle(id: id, at: now)
        // Save and tell the feature.
        save()
    }

    /// Deletes a line.
    /// - Parameter id: The line.
    func delete(_ id: UUID) {
        // Remove it.
        list.delete(id: id)
        // Save and tell the feature.
        save()
    }

    /// Moves lines after a drag in the list.
    /// - Parameters:
    ///   - offsets: The positions of the lines being moved.
    ///   - destination: The position they're dropped before.
    func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        // Reorder.
        list.move(fromOffsets: offsets, toOffset: destination)
        // Save and tell the feature.
        save()
    }

    /// Removes ticked lines whose time has come; called when the list shows and when the
    /// clearing timer fires.
    /// - Parameter now: The current moment.
    func sweep(now: Date = Date()) {
        // Clear what's due.
        let removed = list.clear(at: now, rule: rule, calendar: calendar)
        // Save only when something went.
        if removed > 0 { save() }
    }

    /// The next moment a ticked line will clear, or nil when none will.
    /// - Parameter now: The current moment.
    func nextClearing(after now: Date) -> Date? {
        // Ask the list.
        list.nextClearing(after: now, rule: rule, calendar: calendar)
    }

    /// Re-reads the list after it was changed from outside (Settings' "Remove ticked items").
    func reloadIfChanged() {
        // The saved text.
        let json = settings[ToDoSettings.items]
        // Our own write: nothing new.
        guard json != savedJSON else { return }
        // Remember it.
        savedJSON = json
        // Decode it.
        list = ToDoList(json: json)
        // Tell the feature.
        onChange?()
    }

    /// Writes the list to the settings store and tells the feature.
    private func save() {
        // The new text.
        let json = list.json
        // Remember it before writing, so the change handler sees it as ours.
        savedJSON = json
        // Persist it.
        settings[ToDoSettings.items] = json
        // Let the feature move its timer.
        onChange?()
    }
}
