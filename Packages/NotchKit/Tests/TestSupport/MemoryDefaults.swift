// Foundation provides UserDefaults.
import Foundation

/// Settings for one test, kept in memory.
///
/// `UserDefaults(suiteName:)` with a random name leaves a file in `~/Library/Preferences` for every test
/// that sets something, and `removePersistentDomain` only empties it. This one never touches the disk, and
/// two of them never share anything.
public final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    /// Guards the values; features read settings from several threads.
    private let lock = NSLock()
    /// What was set.
    private var values: [String: Any] = [:]
    /// What's read when nothing was set.
    private var fallbacks: [String: Any] = [:]

    /// Creates empty settings.
    public init() {
        // The suite is never written to, since everything that reads or writes is below. "nil" always works.
        // swift-format-ignore: NeverForceUnwrap
        super.init(suiteName: nil)!
    }

    // MARK: Reading

    /// The value for a name.
    public override func object(forKey name: String) -> Any? {
        // Set, or registered.
        lock.withLock { values[name] ?? fallbacks[name] }
    }

    /// Everything there is.
    public override func dictionaryRepresentation() -> [String: Any] {
        // What was set wins.
        lock.withLock { fallbacks.merging(values) { _, set in set } }
    }

    /// A text.
    public override func string(forKey name: String) -> String? {
        // A number counts too, as in the real ones.
        object(forKey: name) as? String ?? (object(forKey: name) as? NSNumber)?.stringValue
    }

    /// A list.
    public override func array(forKey name: String) -> [Any]? {
        // Only a list.
        object(forKey: name) as? [Any]
    }

    /// A list of texts.
    public override func stringArray(forKey name: String) -> [String]? {
        // Only texts.
        object(forKey: name) as? [String]
    }

    /// A table.
    public override func dictionary(forKey name: String) -> [String: Any]? {
        // Only a table.
        object(forKey: name) as? [String: Any]
    }

    /// Bytes.
    public override func data(forKey name: String) -> Data? {
        // Only bytes.
        object(forKey: name) as? Data
    }

    /// A number, 0 if there's none.
    private func number(_ name: String) -> NSNumber {
        // Texts are read as numbers, as in the real ones.
        object(forKey: name) as? NSNumber ?? NSNumber(value: (object(forKey: name) as? NSString)?.doubleValue ?? 0)
    }

    /// A whole number.
    public override func integer(forKey name: String) -> Int {
        // Rounded towards zero.
        number(name).intValue
    }

    /// A number.
    public override func double(forKey name: String) -> Double {
        // As it is.
        number(name).doubleValue
    }

    /// A shorter number.
    public override func float(forKey name: String) -> Float {
        // As it is.
        number(name).floatValue
    }

    /// Yes or no.
    public override func bool(forKey name: String) -> Bool {
        // "YES" and "true" count as yes.
        (object(forKey: name) as? NSString)?.boolValue ?? number(name).boolValue
    }

    // MARK: Writing

    /// Sets or, with nil, removes a value.
    public override func set(_ value: Any?, forKey name: String) {
        // Kept.
        lock.withLock { values[name] = value }
        // Whoever watches the real ones hears about these too.
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: self)
    }

    /// Sets a whole number.
    public override func set(_ value: Int, forKey name: String) {
        // Like any other.
        set(NSNumber(value: value) as Any?, forKey: name)
    }

    /// Sets a number.
    public override func set(_ value: Double, forKey name: String) {
        // Like any other.
        set(NSNumber(value: value) as Any?, forKey: name)
    }

    /// Sets a shorter number.
    public override func set(_ value: Float, forKey name: String) {
        // Like any other.
        set(NSNumber(value: value) as Any?, forKey: name)
    }

    /// Sets yes or no.
    public override func set(_ value: Bool, forKey name: String) {
        // Like any other.
        set(NSNumber(value: value) as Any?, forKey: name)
    }

    /// Removes a value.
    public override func removeObject(forKey name: String) {
        // Gone.
        set(nil as Any?, forKey: name)
    }

    /// Sets what's read when nothing was set.
    public override func register(defaults: [String: Any]) {
        // Added.
        lock.withLock { fallbacks.merge(defaults) { _, new in new } }
    }

    /// Nothing to write.
    public override func synchronize() -> Bool {
        // Always done.
        true
    }

    // MARK: As a whole

    /// Everything that was set; there's only one domain, whatever it's called.
    public override func persistentDomain(forName domain: String) -> [String: Any]? {
        // As a table.
        lock.withLock { values }
    }

    /// Replaces everything that was set.
    public override func setPersistentDomain(_ domain: [String: Any], forName name: String) {
        // Only this.
        lock.withLock { values = domain }
        // Said.
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: self)
    }

    /// Removes everything that was set.
    public override func removePersistentDomain(forName domain: String) {
        // Nothing left.
        setPersistentDomain([:], forName: domain)
    }
}
