// CoreFoundation provides the dictionaries the Keychain is asked with. Foundation isn't used on purpose: it would
// make the keeper start later and take more memory.
import CoreFoundation
// Darwin provides the user's home folder as the system knows it.
import Darwin
// Security provides the Keychain.
import Security

/// Which secret is meant.
public struct ShelfPlace: Equatable, Sendable {
    /// The service it's filed under.
    public let service: String
    /// Its name.
    public let account: String
    /// What Keychain Access shows.
    public let label: String?
    /// The keychain's file; nil for the login keychain.
    public let keychain: String?

    /// Names a secret.
    /// - Parameters:
    ///   - service: The service it's filed under.
    ///   - account: Its name.
    ///   - label: What Keychain Access shows.
    ///   - keychain: The keychain's file; nil for the login keychain.
    public init(service: String, account: String, label: String? = nil, keychain: String? = nil) {
        // Kept.
        (self.service, self.account, self.label, self.keychain) = (service, account, label, keychain)
    }
}

/// Where parcels lie. Tests have one in memory.
public protocol Shelf {
    /// Whether the keychain is there and open.
    /// - Parameter place: Which secret it's about.
    func isOpen(for place: ShelfPlace) -> Bool
    /// Looks for a parcel.
    /// - Parameter place: Which one.
    /// - Returns: What macOS says, and what was there.
    func find(_ place: ShelfPlace) -> (status: OSStatus, bytes: [UInt8]?)
    /// Puts a new parcel there. What was there goes first, so the new one belongs to the keeper alone.
    /// - Parameters:
    ///   - bytes: The parcel.
    ///   - place: Where.
    /// - Returns: What macOS says.
    func put(_ bytes: [UInt8], at place: ShelfPlace) -> OSStatus
    /// Changes what's in a parcel that belongs to the keeper already.
    /// - Parameters:
    ///   - bytes: The parcel.
    ///   - place: Where.
    /// - Returns: What macOS says.
    func change(_ bytes: [UInt8], at place: ShelfPlace) -> OSStatus
}

/// The old calls that name one keychain file. Apple would rather have programs use the newer kind of keychain, but
/// that one needs a developer certificate. They're behind a protocol, so that only one place has to know that
/// they're old.
private protocol KeychainCalls {
    /// Keeps macOS from ever asking the user anything because of this program.
    func beQuiet()
    /// Opens a keychain file that's there and unlocked.
    /// - Parameter path: Where it is.
    func open(_ path: String) -> SecKeychain?
    /// Deletes an item, whoever it belongs to. The newer call for that only deletes what this program stored.
    /// - Parameter item: The item, as a search found it.
    /// - Returns: What macOS says.
    func delete(_ item: CFTypeRef) -> OSStatus
}

/// The calls themselves.
private struct OldKeychainCalls: KeychainCalls {
    /// Turns dialogs off.
    @available(macOS, deprecated: 10.10)
    func beQuiet() {
        // For the whole program.
        SecKeychainSetUserInteractionAllowed(false)
    }

    /// Opens a keychain file.
    @available(macOS, deprecated: 10.10)
    func open(_ path: String) -> SecKeychain? {
        // The result.
        var keychain: SecKeychain?
        // This always works, even without a file.
        guard SecKeychainOpen(path, &keychain) == errSecSuccess else { return nil }
        // So its state is asked for.
        var status = SecKeychainStatus()
        // There, and unlocked.
        guard SecKeychainGetStatus(keychain, &status) == errSecSuccess, status & kSecUnlockStateStatus != 0 else {
            return nil
        }
        // Open.
        return keychain
    }

    /// Deletes an item.
    @available(macOS, deprecated: 10.10)
    func delete(_ item: CFTypeRef) -> OSStatus {
        // Only what lies in a file.
        guard CFGetTypeID(item) == SecKeychainItemGetTypeID() else { return errSecNoSuchClass }
        // Gone.
        return SecKeychainItemDelete(unsafeDowncast(item, to: SecKeychainItem.self))
    }
}

/// The login keychain.
///
/// It's named by its file. Otherwise macOS would write into whatever keychain is the default, and any program can
/// change which one that is.
public struct KeychainShelf: Shelf {
    /// The old calls.
    private let calls: any KeychainCalls = OldKeychainCalls()

    /// Creates it. From then on nothing this program does makes macOS ask the user something.
    public init() {
        // Whether to ask is up to the app, which knows if the user is there.
        calls.beQuiet()
    }

    /// Where the login keychain is. The home folder comes from the user database and not from the environment.
    private static var loginKeychain: String {
        // The user's entry.
        let home = getpwuid(getuid()).flatMap { $0.pointee.pw_dir }.map { String(cString: $0) }
        // Without one there's no such file, and nothing works.
        return (home ?? "/var/empty") + "/Library/Keychains/login.keychain-db"
    }

    /// The keychain a secret belongs in, if it's open.
    /// - Parameter place: The secret.
    private func keychain(for place: ShelfPlace) -> SecKeychain? {
        // The one that was named, or the login keychain.
        calls.open(place.keychain ?? Self.loginKeychain)
    }

    /// Makes the kind of text the Keychain takes.
    /// - Parameter text: The text.
    static func words(_ text: String) -> CFString {
        // The text as bytes.
        let bytes = Array(text.utf8)
        // Copied. Text that came as text always works.
        return CFStringCreateWithBytes(nil, bytes, bytes.count, CFStringBuiltInEncodings.UTF8.rawValue, false)
    }

    /// Makes the kind of data the Keychain takes.
    /// - Parameter bytes: The data.
    private static func data(_ bytes: [UInt8]) -> CFTypeRef {
        // Copied.
        CFDataCreate(nil, bytes, bytes.count)
    }

    /// Makes the kind of dictionary the Keychain takes.
    /// - Parameter pairs: What's in it.
    private static func dictionary(_ pairs: [(CFString, CFTypeRef?)]) -> CFDictionary {
        // Holds on to what's put into it.
        var (keys, values) = (kCFTypeDictionaryKeyCallBacks, kCFTypeDictionaryValueCallBacks)
        // Empty.
        let dictionary = CFDictionaryCreateMutable(nil, 0, &keys, &values)
        // One after the other.
        for (key, value) in pairs {
            // Only what's there.
            guard let value else { continue }
            // Put in.
            CFDictionarySetValue(
                dictionary, Unmanaged.passUnretained(key).toOpaque(), Unmanaged.passUnretained(value).toOpaque())
        }
        // Done. It's there: making an empty one doesn't fail.
        return dictionary ?? CFDictionaryCreate(nil, nil, nil, 0, nil, nil)
    }

    /// What identifies a secret.
    /// - Parameter place: The secret.
    private static func name(_ place: ShelfPlace) -> [(CFString, CFTypeRef?)] {
        // A password under this service and name.
        [
            (kSecClass, kSecClassGenericPassword), (kSecAttrService, words(place.service)),
            (kSecAttrAccount, words(place.account)),
        ]
    }

    /// What finds a secret in one keychain and nowhere else.
    /// - Parameters:
    ///   - place: The secret.
    ///   - keychain: The keychain.
    private static func search(_ place: ShelfPlace, in keychain: SecKeychain) -> [(CFString, CFTypeRef?)] {
        // Holds on to what's put into it.
        var calls = kCFTypeArrayCallBacks
        // A list of keychains.
        let list = CFArrayCreateMutable(nil, 1, &calls)
        // With one.
        CFArrayAppendValue(list, Unmanaged.passUnretained(keychain).toOpaque())
        // Only there.
        return name(place) + [(kSecMatchSearchList, list)]
    }

    /// Whether the keychain is there and open.
    public func isOpen(for place: ShelfPlace) -> Bool {
        // It can be opened.
        keychain(for: place) != nil
    }

    /// Looks for a parcel.
    public func find(_ place: ShelfPlace) -> (status: OSStatus, bytes: [UInt8]?) {
        // The keychain.
        guard let keychain = keychain(for: place) else { return (errSecInteractionNotAllowed, nil) }
        // What was found.
        var result: CFTypeRef?
        // Its contents, please.
        let query = Self.search(place, in: keychain) + [(kSecReturnData, kCFBooleanTrue)]
        // Looked up.
        let status = SecItemCopyMatching(Self.dictionary(query), &result)
        // Nothing, or not for us.
        guard status == errSecSuccess, let result, CFGetTypeID(result) == CFDataGetTypeID() else {
            return (status, nil)
        }
        // It's data.
        let data = unsafeDowncast(result, to: CFData.self)
        // Copied.
        return (status, Array(UnsafeBufferPointer(start: CFDataGetBytePtr(data), count: CFDataGetLength(data))))
    }

    /// Puts a new parcel there.
    public func put(_ bytes: [UInt8], at place: ShelfPlace) -> OSStatus {
        // The keychain.
        guard let keychain = keychain(for: place) else { return errSecInteractionNotAllowed }
        // The old one goes, also if an earlier version of the app stored it.
        let gone = remove(place, from: keychain)
        // It went, or there was none.
        guard gone == errSecSuccess || gone == errSecItemNotFound else { return gone }
        // The new one.
        let item: [(CFString, CFTypeRef?)] =
            Self.name(place) + [
                (kSecUseKeychain, keychain), (kSecValueData, Self.data(bytes)),
                (kSecAttrLabel, place.label.map(Self.words)),
            ]
        // Stored. If another program was faster, this fails, and nothing is written into that program's item.
        return SecItemAdd(Self.dictionary(item), nil)
    }

    /// Removes what's there.
    /// - Parameters:
    ///   - place: Where.
    ///   - keychain: In which keychain.
    /// - Returns: What macOS says.
    private func remove(_ place: ShelfPlace, from keychain: SecKeychain) -> OSStatus {
        // What was found.
        var result: CFTypeRef?
        // The item itself, not its contents.
        let query = Self.search(place, in: keychain) + [(kSecReturnRef, kCFBooleanTrue)]
        // Looked up.
        let status = SecItemCopyMatching(Self.dictionary(query), &result)
        // Nothing there.
        guard status == errSecSuccess, let result else { return status }
        // Gone.
        return calls.delete(result)
    }

    /// Changes what's in a parcel.
    public func change(_ bytes: [UInt8], at place: ShelfPlace) -> OSStatus {
        // The keychain.
        guard let keychain = keychain(for: place) else { return errSecInteractionNotAllowed }
        // Only its contents.
        return SecItemUpdate(
            Self.dictionary(Self.search(place, in: keychain)), Self.dictionary([(kSecValueData, Self.data(bytes))]))
    }
}
