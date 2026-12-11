// Foundation provides Date, Calendar, UUID and JSON coding.
import Foundation
// NotchKit provides SettingValue.
import NotchKit
// SwiftUI provides the collection move used by list reordering.
import SwiftUI

/// When ticked items leave the checklist by themselves (CAL-08).
enum ToDoClearing: String, CaseIterable, Sendable, SettingValue {
    /// An hour after the item was ticked.
    case afterAnHour
    /// At the start of the day after the item was ticked.
    case nextDay
    /// Ticked items stay until the user deletes them.
    case never

    /// When an item ticked at a given moment clears, or nil when it never does.
    /// - Parameters:
    ///   - doneAt: When the item was ticked.
    ///   - calendar: The calendar that decides where a day starts.
    func clearingDate(forItemDoneAt doneAt: Date, calendar: Calendar) -> Date? {
        // One rule per choice.
        switch self {
        // Sixty minutes later.
        case .afterAnHour: doneAt.addingTimeInterval(3600)
        // Midnight after the day it was ticked on.
        case .nextDay: calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: doneAt))
        // Never.
        case .never: nil
        }
    }
}

/// One line of the checklist.
struct ToDoItem: Codable, Equatable, Identifiable, Sendable {
    /// Stable identity, so ticking and reordering follow the right line.
    let id: UUID
    /// What to do.
    var title: String
    /// When it was ticked, or nil while it's still open.
    var doneAt: Date?

    /// Whether the item is ticked.
    var isDone: Bool {
        // Ticked items carry the moment they were ticked.
        doneAt != nil
    }
}

/// The checklist, in the user's order, with the rules that change it (CAL-08).
///
/// A value type so the rules can be tested with injected dates and calendars, and saved as JSON
/// in the settings store.
struct ToDoList: Equatable, Sendable {
    /// The lines, top first.
    var items: [ToDoItem]

    /// Creates a list.
    /// - Parameter items: The lines, top first.
    init(items: [ToDoItem] = []) {
        // Store the lines.
        self.items = items
    }

    /// Reads a list saved by `json`; empty or unreadable text gives an empty list.
    /// - Parameter json: The saved text.
    init(json: String) {
        // Decode the lines, falling back to none.
        let items = try? JSONDecoder().decode([ToDoItem].self, from: Data(json.utf8))
        // Store them.
        self.items = items ?? []
    }

    /// The list as JSON text, for the settings store.
    var json: String {
        // A fresh encoder.
        let encoder = JSONEncoder()
        // Stable key order, so saving the same list twice writes the same text.
        encoder.outputFormatting = [.sortedKeys]
        // Encode; a list of plain values always encodes, but stay safe without try!.
        guard let data = try? encoder.encode(items) else { return "" }
        // UTF-8 text.
        return String(decoding: data, as: UTF8.self)
    }

    /// How many lines are still open.
    var openCount: Int {
        // Count the unticked ones.
        items.filter { !$0.isDone }.count
    }

    /// Adds a line at the bottom; blank titles are ignored.
    /// - Parameters:
    ///   - title: What to do; surrounding spaces are trimmed.
    ///   - id: The new line's identity (tests pass a fixed one).
    /// - Returns: The new line, or nil when the title was blank.
    @discardableResult
    mutating func add(_ title: String, id: UUID = UUID()) -> ToDoItem? {
        // Drop spaces and line breaks around the text.
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing to add.
        guard !trimmed.isEmpty else { return nil }
        // The new line starts open.
        let item = ToDoItem(id: id, title: trimmed, doneAt: nil)
        // At the bottom.
        items.append(item)
        // Hand it back.
        return item
    }

    /// Ticks or unticks a line; unknown IDs are ignored.
    /// - Parameters:
    ///   - done: Whether it's ticked.
    ///   - id: The line.
    ///   - now: The moment of ticking, which starts its clearing clock.
    mutating func setDone(_ done: Bool, id: UUID, at now: Date) {
        // Find the line.
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        // Already in that state: keep its original tick time.
        guard items[index].isDone != done else { return }
        // Ticked lines remember when; unticked lines forget.
        items[index].doneAt = done ? now : nil
    }

    /// Flips a line between ticked and open; unknown IDs are ignored.
    /// - Parameters:
    ///   - id: The line.
    ///   - now: The moment of ticking.
    mutating func toggle(id: UUID, at now: Date) {
        // The line's current state.
        guard let item = items.first(where: { $0.id == id }) else { return }
        // The opposite.
        setDone(!item.isDone, id: id, at: now)
    }

    /// Removes a line; unknown IDs are ignored.
    /// - Parameter id: The line.
    mutating func delete(id: UUID) {
        // Filter it out.
        items.removeAll { $0.id == id }
    }

    /// Moves lines, the way a SwiftUI list's drag reports it.
    /// - Parameters:
    ///   - offsets: The positions of the lines being moved.
    ///   - destination: The position they're dropped before.
    mutating func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        // Ignore positions that don't exist, which a stale drag could report.
        guard offsets.allSatisfy({ items.indices.contains($0) }), destination <= items.count else { return }
        // SwiftUI's own reordering.
        items.move(fromOffsets: offsets, toOffset: destination)
    }

    /// Removes every ticked line now, whatever the clearing rule.
    /// - Returns: How many lines went.
    @discardableResult
    mutating func removeTicked() -> Int {
        // Count before.
        let before = items.count
        // Keep open lines.
        items.removeAll { $0.isDone }
        // The difference.
        return before - items.count
    }

    /// Removes ticked lines whose clearing time has come.
    /// - Parameters:
    ///   - now: The current moment.
    ///   - rule: When ticked lines clear.
    ///   - calendar: The calendar that decides where a day starts.
    /// - Returns: How many lines went.
    @discardableResult
    mutating func clear(at now: Date, rule: ToDoClearing, calendar: Calendar) -> Int {
        // Count before.
        let before = items.count
        // Drop every ticked line whose clearing time is now or earlier.
        items.removeAll { item in
            // Open lines stay.
            guard let doneAt = item.doneAt else { return false }
            // Lines that never clear stay.
            guard let clearsAt = rule.clearingDate(forItemDoneAt: doneAt, calendar: calendar) else { return false }
            // Due lines go.
            return clearsAt <= now
        }
        // The difference.
        return before - items.count
    }

    /// The next moment a ticked line will clear, or nil when none will.
    /// - Parameters:
    ///   - now: The current moment; times already past are ignored.
    ///   - rule: When ticked lines clear.
    ///   - calendar: The calendar that decides where a day starts.
    func nextClearing(after now: Date, rule: ToDoClearing, calendar: Calendar) -> Date? {
        // Every ticked line's clearing time.
        let dates = items.compactMap { item -> Date? in
            // Open lines don't clear.
            guard let doneAt = item.doneAt else { return nil }
            // The rule decides.
            return rule.clearingDate(forItemDoneAt: doneAt, calendar: calendar)
        }
        // The earliest one still ahead.
        return dates.filter { $0 > now }.min()
    }
}

/// How the one-shot clearing timer is timed.
enum ToDoClearingSchedule {
    /// The longest a clearing may run late, in seconds: the list is also checked whenever it shows,
    /// so a late timer is never seen.
    static let maximumLeeway: TimeInterval = 600

    /// How late macOS may fire a timer set `interval` seconds ahead: 10% (PRD rule 2), at least a
    /// second and at most `maximumLeeway`.
    /// - Parameter interval: Seconds until the timer is due.
    static func leeway(for interval: TimeInterval) -> TimeInterval {
        // Ten percent, kept between one second and ten minutes.
        min(max(interval * 0.1, 1), maximumLeeway)
    }
}
