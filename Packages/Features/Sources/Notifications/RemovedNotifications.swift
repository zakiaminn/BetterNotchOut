// Foundation provides JSON.
import Foundation
// SystemBridge provides the entries of macOS's list.
import SystemBridge

/// What the user removed or cleared. macOS's own list keeps it and names it again at every look, so the
/// island has to remember what to leave out.
///
/// Stored are only macOS's numbers and random identifiers for entries, which say nothing to anybody without
/// macOS's list. What a notification said stays in memory, where it tells a renewal; after a restart it's
/// read from macOS's list again, as long as the entry is there.
struct RemovedNotifications {
    /// What's stored.
    private struct Stored: Codable {
        /// The last look before "Clear list".
        var cleared: NotificationLook?
        /// The entries removed since then: their numbers, by identifier.
        var numbers: [String: Int64]
    }

    /// How many are remembered one by one.
    static let limit = 200

    /// The last look before the list was cleared. Everything macOS had then stays away.
    private var cleared: NotificationLook?
    /// The numbers of single entries that stay away too, by identifier.
    private var numbers: [String: Int64]
    /// The notifications themselves, latest last. Never stored.
    private var notices: [MirroredNotification] = []

    /// Reads what an earlier run stored; damaged text reads as nothing.
    /// - Parameter text: The setting's text.
    init(stored text: String = "") {
        // Usually nothing.
        let stored = try? JSONDecoder().decode(Stored.self, from: Data(text.utf8))
        // Kept.
        cleared = stored?.cleared
        // Kept.
        numbers = stored?.numbers ?? [:]
    }

    /// The text to store, or nil when there's nothing.
    var stored: String? {
        // Nothing to remember.
        guard cleared != nil || !numbers.isEmpty else { return nil }
        // The same text for the same contents.
        let encoder = JSONEncoder()
        // By name.
        encoder.outputFormatting = .sortedKeys
        // As text.
        return (try? encoder.encode(Stored(cleared: cleared, numbers: numbers)))
            .map { String(decoding: $0, as: UTF8.self) }
    }

    /// Whether this very notification was removed, by its identifier or with the whole list.
    /// - Parameter item: The notification.
    func has(_ item: MirroredNotification) -> Bool {
        // One by one, before a restart or since.
        numbers[item.id] != nil || cleared?.had(item) == true
            // Or known from its banner, under either name.
            || notices.contains { $0.id == item.id || item.listID != nil && $0.listID == item.listID }
    }

    /// Remembers a notification the user removed. It takes the place of what it renews.
    /// - Parameter item: The notification.
    mutating func insert(_ item: MirroredNotification) {
        // Once is enough.
        forget(item)
        // For telling its renewals.
        notices.append(item)
        // The oldest make room.
        if notices.count > Self.limit { notices.removeFirst(notices.count - Self.limit) }
        // Only entries of macOS's list come back, and "Clear list" covers most of them already.
        guard let listID = item.listID, let number = item.number, cleared?.had(item) != true else { return }
        // For telling it again after a restart.
        numbers[listID] = number
        // The oldest makes room.
        if numbers.count > Self.limit, let oldest = numbers.min(by: { $0.value < $1.value }) {
            // Forgotten.
            numbers[oldest.key] = nil
        }
    }

    /// Remembers that the whole list was cleared.
    /// - Parameters:
    ///   - items: What was listed, newest first.
    ///   - look: The last look at macOS's list.
    mutating func clear(_ items: [MirroredNotification], after look: NotificationLook) {
        // Also covers what was too far down to be read, and what was removed before.
        cleared = look
        // Nothing else is needed for those.
        numbers = [:]
        // For telling renewals, and for what macOS's list didn't have yet; the newest last.
        for item in items.reversed() { insert(item) }
    }

    /// Whether an entry of macOS's list stays away. That's what was removed, and what renews it without a
    /// banner; from then on the renewal counts as removed.
    /// - Parameter item: The entry.
    mutating func keepsAway(_ item: MirroredNotification) -> Bool {
        // A new one, unless it's an old one under another name.
        if !has(item) {
            // Its banner was removed before macOS's list had it.
            if let banner = notices.firstIndex(where: { $0.isSame(as: item) }) {
                // One banner stands for one entry; the next with the same words is new.
                notices.remove(at: banner)
            } else if !item.isQuiet || !notices.contains(where: item.isRenewal) {
                // Really new, or renewed with a banner, which is news again.
                return false
            }
        }
        // By its latest name, and with its words, which aren't known yet after a restart.
        insert(item)
        // Not listed.
        return true
    }

    /// Forgets a notification that is listed again, and what it renews.
    /// - Parameter item: The notification.
    mutating func forget(_ item: MirroredNotification) {
        // macOS has taken out what this renews.
        for earlier in notices where item.isRenewal(of: earlier) { numbers[earlier.listID ?? earlier.id] = nil }
        // Neither the earlier ones nor this one.
        notices.removeAll { $0.id == item.id || item.isRenewal(of: $0) }
        // Nor what an earlier run knew.
        numbers[item.id] = nil
    }

    /// Forgets the entries macOS doesn't have any more.
    /// - Parameter entries: The newest entries of macOS's list.
    mutating func tidy(_ entries: [StoredNotification]) {
        // Nothing left that could come back.
        guard let oldest = entries.map(\.id).min() else {
            // Not from "Clear list".
            cleared = nil
            // Nor one by one.
            numbers = [:]
            // Done.
            return
        }
        // What's there.
        let listed = Set(entries.map(\.listID))
        // Those, and what may be further down; it moves up when others are taken out.
        numbers = numbers.filter { listed.contains($0.key) || $0.value < oldest }
    }
}
