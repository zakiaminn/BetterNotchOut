// KeeperInterface provides the names both sides agree on.
import KeeperInterface
// Security provides the Keychain's answers.
import Security

/// Decides what the app gets. It only ever hears from the app itself: `KeeperService` turns everybody else away.
public struct Keeper {
    /// Where the parcels lie.
    private let shelf: any Shelf

    /// Creates it.
    /// - Parameter shelf: Where the parcels lie.
    public init(shelf: any Shelf) {
        // Kept.
        self.shelf = shelf
    }

    /// Reads a secret.
    ///
    /// Versions of the app older than the newest one that has seen it don't get it. Otherwise a mistake in an old
    /// version would stay useful to other programs forever, because anybody can still download and start that one.
    /// - Parameters:
    ///   - place: Which secret.
    ///   - version: The version of the app that asks.
    /// - Returns: How it went, and the secret.
    public func read(_ place: ShelfPlace, for version: AppVersion) -> (status: Int64, secret: [UInt8]?) {
        // The app can ask the user to unlock it.
        guard shelf.isOpen(for: place) else { return (KeeperInterface.Status.locked, nil) }
        // Look.
        let (status, bytes) = shelf.find(place)
        // Nothing there, or it belongs to another program, like an earlier version of the app.
        guard status == errSecSuccess, let bytes else { return (Int64(status), nil) }
        // Ours, unless somebody has written into it.
        guard let parcel = Parcel(bytes) else { return (KeeperInterface.Status.unreadable, nil) }
        // A newer version was here.
        guard version >= parcel.version else { return (KeeperInterface.Status.newer, nil) }
        // The first time a newer version asks, the older ones are locked out. If it doesn't work, the next time will.
        if version > parcel.version {
            _ = shelf.change(Parcel(version: version, secret: parcel.secret).bytes, at: place)
        }
        // There it is.
        return (KeeperInterface.Status.fine, parcel.secret)
    }

    /// Stores a secret in place of the one that's there.
    /// - Parameters:
    ///   - place: Which secret.
    ///   - version: The version of the app that brings it.
    ///   - fetch: Gets the secret from the app. It's only called if the keychain is open.
    /// - Returns: How it went.
    public func write(_ place: ShelfPlace, for version: AppVersion, fetch: () -> [UInt8]?) -> Int64 {
        // The old one stays where it is.
        guard shelf.isOpen(for: place) else { return KeeperInterface.Status.locked }
        // The secret.
        guard let secret = fetch() else { return KeeperInterface.Status.misunderstood }
        // Stored.
        return Int64(shelf.put(Parcel(version: version, secret: secret).bytes, at: place))
    }
}
