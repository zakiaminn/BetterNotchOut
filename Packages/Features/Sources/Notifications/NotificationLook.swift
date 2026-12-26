// Foundation provides dates.
import Foundation

/// One look at macOS's list. What the list had then is old, whatever else turns up is new.
struct NotificationLook: Codable, Equatable {
    /// The newest entry's number.
    let number: Int64
    /// The newest entry's identifier.
    let listID: String
    /// When it was.
    let date: Date

    /// Whether the list had an entry already, also one too far down to be read.
    /// - Parameter item: The entry.
    func had(_ item: MirroredNotification) -> Bool {
        // A higher number came later, and a banner says nothing about the list.
        guard let number = item.number, number <= self.number else { return false }
        // When macOS takes the newest entry out, as it does to renew it, the next one gets its number.
        if number == self.number, item.listID != listID { return false }
        // When it takes out several, a new one can get a lower number too. That one came after the look.
        return item.date <= date
    }
}
