// NotchKit provides the people.
import NotchKit

/// Contacts that can be allowed while a test runs. Nobody is found before that, as with the real ones.
actor MadeUpContacts: PersonFinding {
    /// The people, by what they're looked up with.
    private let people: [String: Person]
    /// Whether the app may look.
    private var isAllowed = false

    /// Creates contacts that nobody allowed yet.
    /// - Parameter people: The people, by what they're looked up with.
    init(_ people: [String: Person]) {
        // Kept.
        self.people = people
    }

    /// The user allows Contacts.
    func allow() {
        // From now on.
        isAllowed = true
    }

    /// Who that is, if the app may know.
    /// - Parameter text: A phone number, an email address or a name.
    func person(for text: String) -> Person? {
        // Nobody without access.
        isAllowed ? people[text] : nil
    }
}
