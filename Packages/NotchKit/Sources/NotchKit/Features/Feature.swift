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

    /// Creates a context.
    /// - Parameters:
    ///   - featureID: The feature it belongs to.
    ///   - settings: The shared settings store.
    ///   - permissions: The shared permissions center.
    ///   - tabs: The shared tab registry.
    public init(featureID: FeatureID, settings: SettingsStore, permissions: PermissionsCenter, tabs: TabRegistry) {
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
