// Contacts provides the address book.
import Contacts
// Foundation provides string comparison.
import Foundation

/// One way to reach a contact: a phone number or an email address.
struct ContactHandle: Equatable, Hashable, Identifiable, Sendable {
    /// The number or address.
    let value: String
    /// Its label in Contacts, like "mobile" or "home".
    let label: String
    /// Whether it's a phone number (SMS needs one).
    let isPhone: Bool

    /// The value identifies the handle.
    var id: String {
        // The number or address.
        value
    }
}

/// A contact found by name, with the ways to reach them.
struct ContactCard: Equatable, Identifiable, Sendable {
    /// Contacts' identifier.
    let id: String
    /// The full name.
    let name: String
    /// Phone numbers first, then emails.
    let handles: [ContactHandle]
}

/// Finds contacts by name, behind a protocol so tests use a fake and never read the user's real
/// address book.
protocol ContactFinding: Sendable {
    /// Contacts whose name matches.
    /// - Parameter name: What the user typed.
    func contacts(matching name: String) async throws -> [ContactCard]
}

/// The real address book: one `CNContactStore`, owned by an actor so searches never run on the
/// main thread. Opened on the first search, which only happens once Contacts access is allowed.
actor SystemContactFinder: ContactFinding {
    /// The open address book, or nil until first use.
    private var store: CNContactStore?

    /// Contacts whose name matches, with their numbers and addresses.
    /// - Parameter name: What the user typed.
    func contacts(matching name: String) throws -> [ContactCard] {
        // The address book, opened once.
        let store = store ?? CNContactStore()
        // Keep it.
        self.store = store
        // Just the name, numbers and addresses.
        let keys: [CNKeyDescriptor] = [
            // Whatever the formatter needs for a full name.
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
            // Phone numbers.
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            // Email addresses.
            CNContactEmailAddressesKey as CNKeyDescriptor,
        ]
        // Contacts' own name search (given, family, nickname…).
        let found = try store.unifiedContacts(
            matching: CNContact.predicateForContacts(matchingName: name), keysToFetch: keys)
        // As plain values.
        return found.map { contact in
            // Phone numbers, with their labels.
            let phones = contact.phoneNumbers.map { labeled in
                // The number as written in Contacts.
                ContactHandle(value: labeled.value.stringValue, label: Self.label(labeled.label), isPhone: true)
            }
            // Email addresses, with their labels.
            let emails = contact.emailAddresses.map { labeled in
                // The address.
                ContactHandle(value: String(labeled.value), label: Self.label(labeled.label), isPhone: false)
            }
            // The card.
            return ContactCard(
                id: contact.identifier, name: CNContactFormatter.string(from: contact, style: .fullName) ?? name,
                handles: phones + emails)
        }
    }

    /// A Contacts label in the user's language ("_$!<Mobile>!$_" → "mobile").
    /// - Parameter label: The raw label, or nil.
    private static func label(_ label: String?) -> String {
        // No label, no text.
        guard let label else { return "" }
        // Contacts translates its own labels.
        return CNLabeledValue<NSString>.localizedString(forLabel: label)
    }
}

/// Orders contact search results so the closest name comes first (HOME-11).
enum ContactMatching {
    /// The most contacts offered at once.
    static let limit = 5

    /// The contacts worth offering for a typed name, best first: exact names, then names that
    /// start with it, then names with a word that starts with it, then the rest the search found.
    /// Contacts with no number or address are left out.
    /// - Parameters:
    ///   - cards: What the address book found.
    ///   - query: What the user typed.
    static func rank(_ cards: [ContactCard], for query: String) -> [ContactCard] {
        // Compare without case or accents.
        let folded = fold(query)
        // Score every reachable card.
        let scored = cards.filter { !$0.handles.isEmpty }.map { card in
            // Lower is better.
            (card: card, score: score(name: fold(card.name), query: folded))
        }
        // Best score first, then alphabetically; only the first few.
        return scored.sorted { ($0.score, $0.card.name) < ($1.score, $1.card.name) }.prefix(limit).map(\.card)
    }

    /// How well a name matches: 0 exact, 1 prefix, 2 a word's prefix, 3 anything else.
    /// - Parameters:
    ///   - name: The folded name.
    ///   - query: The folded query.
    static func score(name: String, query: String) -> Int {
        // The whole name.
        if name == query { return 0 }
        // The start of the name.
        if name.hasPrefix(query) { return 1 }
        // The start of a later word ("smith" in "anna smith").
        if name.split(separator: " ").contains(where: { $0.hasPrefix(query) }) { return 2 }
        // Found by the address book for another reason (a nickname, a middle name).
        return 3
    }

    /// Lowercased, accent-free and trimmed, for comparing names.
    /// - Parameter text: A name or query.
    static func fold(_ text: String) -> String {
        // Fold, then trim.
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            // Drop surrounding spaces.
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
