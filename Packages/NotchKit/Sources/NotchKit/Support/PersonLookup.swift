// Contacts provides the address book.
import Contacts
// Foundation provides Data.
import Foundation

/// Someone in the address book, for a call or a message.
public struct Person: Equatable, Sendable {
    /// Their full name.
    public let name: String
    /// Their picture, if they have one.
    public let picture: Data?
    /// Their phone numbers.
    public let phoneNumbers: [String]

    /// Creates a person.
    /// - Parameters:
    ///   - name: Their full name.
    ///   - picture: Their picture.
    ///   - phoneNumbers: Their phone numbers.
    public init(name: String, picture: Data? = nil, phoneNumbers: [String] = []) {
        // Kept.
        self.name = name
        // Kept.
        self.picture = picture
        // Kept.
        self.phoneNumbers = phoneNumbers
    }
}

/// Finds who a phone number, email address or name belongs to.
public protocol PersonFinding: Sendable {
    /// The person, or nil when there's nobody, or no Contacts access.
    /// - Parameter text: A phone number, an email address or a full name.
    func person(for text: String) async -> Person?
}

/// The address book. Only looks when Contacts access is already allowed, and never asks for it.
public actor SystemPersonFinder: PersonFinding {
    /// The open address book, once used.
    private var store: CNContactStore?

    /// Creates a finder.
    public init() {}

    /// The person, or nil when there's nobody, or no Contacts access.
    /// - Parameter text: A phone number, an email address or a full name.
    public func person(for text: String) -> Person? {
        // Without surrounding spaces.
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Allowed, and something to look for.
        guard !text.isEmpty, CNContactStore.authorizationStatus(for: .contacts) == .authorized else { return nil }
        // Opened once.
        let store = store ?? CNContactStore()
        // Kept.
        self.store = store
        // How to look, by what the text is.
        let predicate =
            switch PersonText.kind(of: text) {
            // By address.
            case .email: CNContact.predicateForContacts(matchingEmailAddress: text)
            // By number, however it's written.
            case .phone: CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: text))
            // By name.
            case .name: CNContact.predicateForContacts(matchingName: text)
            }
        // What to read.
        let keys: [CNKeyDescriptor] = [
            // Whatever the full name needs.
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
            // A small picture is enough.
            CNContactThumbnailImageDataKey as CNKeyDescriptor,
            // To call back.
            CNContactPhoneNumbersKey as CNKeyDescriptor,
        ]
        // The first; a name shared by several people says nothing about which one it is.
        guard let found = try? store.unifiedContacts(matching: predicate, keysToFetch: keys), let contact = found.first,
            found.count == 1 || PersonText.kind(of: text) != .name
        else { return nil }
        // As plain values.
        return Person(
            name: CNContactFormatter.string(from: contact, style: .fullName) ?? text,
            picture: contact.thumbnailImageData, phoneNumbers: contact.phoneNumbers.map(\.value.stringValue))
    }
}

/// Tells phone numbers, email addresses and names apart.
enum PersonText {
    /// What a text is.
    enum Kind: Equatable {
        /// An email address.
        case email
        /// A phone number.
        case phone
        /// Anything else.
        case name
    }

    /// The characters phone numbers are written with.
    private static let phoneCharacters = CharacterSet(charactersIn: "+0123456789 ()-./\u{A0}\u{2011}")

    /// What a text is.
    /// - Parameter text: The text.
    static func kind(of text: String) -> Kind {
        // An address has an @ and no spaces.
        if text.contains("@"), !text.contains(" ") { return .email }
        // A number has three digits at least and nothing but number characters.
        if text.filter(\.isNumber).count >= 3, text.unicodeScalars.allSatisfy(phoneCharacters.contains) {
            return .phone
        }
        // Else a name.
        return .name
    }
}

/// People a test makes up.
public struct MemoryPersonFinder: PersonFinding {
    /// People by what they're looked up with.
    private let people: [String: Person]

    /// Creates the double.
    /// - Parameter people: People by what they're looked up with.
    public init(_ people: [String: Person] = [:]) {
        // Kept.
        self.people = people
    }

    /// By the exact text.
    /// - Parameter text: The text.
    public func person(for text: String) async -> Person? {
        // As given.
        people[text]
    }
}
