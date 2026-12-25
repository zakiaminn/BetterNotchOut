// CryptoKit provides SHA-256.
import CryptoKit
// Foundation provides dates.
import Foundation

/// A short text that stands for a longer one and says nothing about it.
enum Fingerprint {
    /// The same text always gets the same fingerprint, on every Mac and after every start.
    /// - Parameter text: The text.
    static func of(_ text: String) -> String {
        // Half of a SHA-256 is plenty to tell a few hundred events apart.
        SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

/// The events the user dismissed or joined on the island; they stay away, also after the app restarts (CAL-04).
///
/// What's stored is a fingerprint and a date for each. An event's ID can hold a server's path or an address, so
/// not even that is written down. The ID also has the event's start in it, so an event that moves is a new one
/// and shows again.
struct DismissedEvents: Equatable {
    /// One of them, as it's stored.
    private struct Entry: Codable {
        /// The fingerprint of the event's ID.
        let event: String
        /// When it can be forgotten.
        let until: Date
    }

    /// When each can be forgotten, by the fingerprint of its ID.
    private var untils: [String: Date]

    /// Reads what an earlier run stored; damaged text reads as nothing.
    /// - Parameter text: The setting's text.
    init(stored text: String) {
        // One entry per event; the later date wins if one is there twice.
        untils = Dictionary(
            JSONSetting.decode([Entry].self, from: text).map { ($0.event, $0.until) }, uniquingKeysWith: max)
    }

    /// The text to store, always in the same order, or nil when there's nothing.
    var stored: String? {
        // Nothing to remember.
        guard !untils.isEmpty else { return nil }
        // By fingerprint.
        return JSONSetting.encode(untils.sorted { $0.key < $1.key }.map { Entry(event: $0.key, until: $0.value) })
    }

    /// Whether an event was dismissed or joined.
    /// - Parameter event: The event.
    func contains(_ event: CalendarEvent) -> Bool {
        // No fingerprint to work out when nothing was dismissed.
        !untils.isEmpty && untils[Fingerprint.of(event.id)] != nil
    }

    /// Remembers an event.
    /// - Parameter event: The event.
    mutating func insert(_ event: CalendarEvent) {
        // As long as it could come back.
        untils[Fingerprint.of(event.id)] = Self.lastChance(of: event)
    }

    /// Forgets events that can't come back.
    /// - Parameters:
    ///   - events: The events as they are now. One that lasts longer than it did is remembered longer.
    ///   - now: The moment.
    mutating func tidy(events: [CalendarEvent], now: Date) {
        // Nothing to do, as on most days.
        guard !untils.isEmpty else { return }
        // Each event that's still there.
        for event in events {
            // Its fingerprint.
            let key = Fingerprint.of(event.id)
            // Remembered, but not for long enough any more.
            if let until = untils[key], until < Self.lastChance(of: event) { untils[key] = Self.lastChance(of: event) }
        }
        // Only those that could still come back. An event that was deleted goes with its date.
        untils = untils.filter { $0.value > now }
    }

    /// From when on an event can't be on the island any more, whatever the settings say.
    /// - Parameter event: The event.
    private static func lastChance(of event: CalendarEvent) -> Date {
        // With "until dismissed" it's there for a day after its end. The user can choose that at any time, so
        // the date is the same with the other choices.
        event.end.addingTimeInterval(CalendarModel.longestAfterEnd)
    }
}
