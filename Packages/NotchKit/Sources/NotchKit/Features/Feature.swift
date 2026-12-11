// Foundation provides basic types.
import Foundation
// OSLog provides Logger.
import OSLog

/// A feature's stable identifier, used in settings keys and logs. Never rename one.
public struct FeatureID: Hashable, Sendable, Comparable, CustomStringConvertible, ExpressibleByStringLiteral {
    /// The raw key, lowercase and dot-free, e.g. "sample".
    public let rawValue: String

    /// Creates an identifier.
    /// - Parameter rawValue: The raw key.
    public init(_ rawValue: String) {
        // Store the key.
        self.rawValue = rawValue
    }

    /// Lets features write `static let id: FeatureID = "sample"`.
    /// - Parameter value: The raw key.
    public init(stringLiteral value: String) {
        // Same as the plain initializer.
        self.init(value)
    }

    /// Orders identifiers alphabetically.
    public static func < (lhs: FeatureID, rhs: FeatureID) -> Bool {
        // Compare raw keys.
        lhs.rawValue < rhs.rawValue
    }

    /// The raw key, for logs.
    public var description: String {
        // Just the key.
        rawValue
    }
}

/// A user-facing capability that can be turned on and off (PRD §8.3).
///
/// To add a feature, write a class conforming to `Feature` anywhere in the Features package. It
/// is found at launch by `FeatureDiscovery`; no list to edit. It is constructed only when enabled
/// and released when disabled.
///
/// Rules:
/// - acquire timers, observers, tasks, taps and windows through `context.resources`;
/// - `stop()` must release all of them (the lifecycle test fails otherwise);
/// - never block the main thread: Accessibility and window-server calls go through SystemBridge.
@MainActor
public protocol Feature: AnyObject {
    /// Stable key, used in settings and logs.
    static var id: FeatureID { get }
    /// Permissions the feature can't run without; the registry won't start it until they're granted.
    static var requiredPermissions: Set<Permission> { get }
    /// The name shown in Settings.
    static var displayName: String { get }
    /// One sentence shown under the name in Settings.
    static var summary: String { get }
    /// Whether a fresh install has it on.
    static var isEnabledByDefault: Bool { get }

    /// Creates the feature. Keep this cheap: real work belongs in `start()`.
    /// - Parameter context: The feature's ledger and the shared services.
    init(context: FeatureContext)

    /// Adds observers, timers, taps and windows (through `context.resources`).
    func start() async throws

    /// Removes every one of them. Verified by the lifecycle tests.
    func stop() async
}

/// Defaults so simple features only declare what they need.
extension Feature {
    /// No permissions by default.
    public static var requiredPermissions: Set<Permission> {
        // Empty set.
        []
    }

    /// No summary by default.
    public static var summary: String {
        // Empty string.
        ""
    }

    /// Features are off until the user turns them on, unless they say otherwise.
    public static var isEnabledByDefault: Bool {
        // Off.
        false
    }
}

/// What a running feature gets from the core.
@MainActor
public final class FeatureContext {
    /// The feature this context belongs to.
    public let featureID: FeatureID
    /// Everything the feature holds; emptied by `stop()`.
    public let resources: ResourceLedger
    /// Typed user preferences.
    public let settings: SettingsStore
    /// Permission states and requests.
    public let permissions: PermissionsCenter
    /// The feature's own log category.
    public let logger: Logger
    /// Where tabs are registered.
    private let tabs: TabRegistry
    /// Where header buttons are registered.
    private let buttons: HeaderButtonRegistry
    /// Where status items beside the notch are posted.
    private let status: StatusRegistry
    /// The cards running features offer to the Home tab (HOME-02). Add cards with
    /// `addHomeCard(_:)`; the Home feature reads the registry to lay them out.
    public let homeCards: HomeCardRegistry

    /// Creates a context.
    /// - Parameters:
    ///   - featureID: The feature it belongs to.
    ///   - settings: The shared settings store.
    ///   - permissions: The shared permissions center.
    ///   - tabs: The shared tab registry.
    ///   - buttons: The shared header-button registry.
    ///   - status: The shared status registry.
    ///   - homeCards: The shared Home card registry.
    public init(
        featureID: FeatureID,
        settings: SettingsStore,
        permissions: PermissionsCenter,
        tabs: TabRegistry,
        buttons: HeaderButtonRegistry = HeaderButtonRegistry(),
        status: StatusRegistry = StatusRegistry(),
        homeCards: HomeCardRegistry = HomeCardRegistry()
    ) {
        // Remember the owner.
        self.featureID = featureID
        // Every context gets a fresh, empty ledger.
        self.resources = ResourceLedger()
        // Share the settings store.
        self.settings = settings
        // Share the permissions center.
        self.permissions = permissions
        // A per-feature log category.
        self.logger = Log.feature(featureID.rawValue)
        // Share the tab registry.
        self.tabs = tabs
        // Share the header-button registry.
        self.buttons = buttons
        // Share the status registry.
        self.status = status
        // Share the Home card registry.
        self.homeCards = homeCards
    }

    /// Adds a tab to the open island; it's removed automatically when the feature stops.
    /// - Parameter tab: The tab to show.
    /// - Returns: A ledger token, to remove the tab early.
    @discardableResult
    public func addTab(_ tab: IslandTab) -> ResourceLedger.Token {
        // Show the tab.
        tabs.add(tab)
        // Removing it is the release.
        return resources.track(.registration) { [tabs] in
            // Take the tab away again.
            tabs.remove(id: tab.id)
        }
    }

    /// Adds a header button to the open island (CORE-08); removed automatically when the feature stops.
    /// The user still chooses whether it shows, in Settings → Tabs.
    /// - Parameter button: The button.
    /// - Returns: A ledger token, to remove the button early.
    @discardableResult
    public func addHeaderButton(_ button: IslandHeaderButton) -> ResourceLedger.Token {
        // Offer the button.
        buttons.add(button)
        // Removing it is the release.
        return resources.track(.registration) { [buttons] in
            // Take the button away again.
            buttons.remove(id: button.id)
        }
    }

    /// Posts a status item beside the notch (CORE-10); removed automatically when the feature stops.
    ///
    /// Call `updateStatus(_:)` to change it and release the token to take it down early.
    /// - Parameter item: The item.
    /// - Returns: A ledger token, to remove the item early.
    @discardableResult
    public func showStatus(_ item: IslandStatusItem) -> ResourceLedger.Token {
        // Post the item.
        status.set(item)
        // Removing it is the release.
        return resources.track(.registration) { [status] in
            // Take the item down.
            status.remove(id: item.id)
        }
    }

    /// Offers a card to the Home tab (HOME-02); removed automatically when the feature stops.
    /// The user still decides where it sits, how big it is and whether it shows.
    /// - Parameter card: The card.
    /// - Returns: A ledger token, to remove the card early.
    @discardableResult
    public func addHomeCard(_ card: HomeCard) -> ResourceLedger.Token {
        // Offer the card.
        homeCards.add(card)
        // Removing it is the release.
        return resources.track(.registration) { [homeCards] in
            // Take the card away again.
            homeCards.remove(id: card.id)
        }
    }

    /// Changes a status item already posted with `showStatus(_:)`.
    /// - Parameter item: The new version, with the same ID.
    public func updateStatus(_ item: IslandStatusItem) {
        // Replace it in place.
        status.set(item)
    }

    /// Marks one of this feature's tabs as the current activity, or clears it (CORE-06).
    /// - Parameter tabID: The tab, or nil when the activity ended.
    public func setActivityTab(_ tabID: String?) {
        // Forward to the registry.
        tabs.setActivityTab(tabID)
    }

    /// Runs `handler` whenever a setting changes, until the feature stops.
    /// - Parameters:
    ///   - key: The setting to watch.
    ///   - handler: Receives the new value.
    @discardableResult
    public func onSettingChange<Value>(
        _ key: SettingKey<Value>,
        perform handler: @escaping @MainActor (Value) -> Void
    ) -> ResourceLedger.Token {
        // Subscribe, and let the ledger cancel it on stop.
        resources.own(settings.onChange(of: key, perform: handler))
    }
}
