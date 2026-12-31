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

/// A user-facing capability that can be turned on and off.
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
    /// How to check and ask for the permissions that `PermissionsCenter.registerCoreDescriptors()` doesn't
    /// know: the required ones, and every other one that the settings page has a row for. They belong here and
    /// not in `start()`. That only runs once everything required is granted, so the feature would wait forever,
    /// and the pages are built before it, so the row would never show. Naming one asks for nothing.
    static var permissionDescriptors: [PermissionDescriptor] { get }
    /// The name shown in Settings.
    static var displayName: String { get }
    /// One sentence shown under the name in Settings.
    static var summary: String { get }
    /// The group it's in, in Settings. There's no default on purpose: a feature that nobody can find isn't finished.
    static var group: FeatureGroup { get }
    /// Whether a fresh install has it on.
    static var isEnabledByDefault: Bool { get }
    /// The header button that starts the feature, if nothing else on the island shows that it's there.
    static var startButton: StartButton? { get }

    /// The feature's own Settings page, listed whether or not the feature is on; nil for none.
    /// Use `FeatureSettingsContext.pageID(for:)` as its ID and `FeatureSettingsPages.order` as its
    /// order, and start it with `context.enabledRow()`.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage?

    /// Takes back what the feature changed outside the app's own folder, settings and Keychain entries: a
    /// line in another program's file, a limit that outlives the app. Called when the app is reset or
    /// uninstalled, after every feature was stopped, and also for features that have long been off.
    /// - Parameter places: Where things are.
    /// - Parameter settings: The settings, before they're deleted.
    /// - Returns: What couldn't be taken back, in the user's words; empty when everything went well.
    static func undoOutsideChanges(places: AppPlaces, settings: SettingsStore) async -> [String]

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

    /// Nothing by default: the core knows the permissions that most features need.
    public static var permissionDescriptors: [PermissionDescriptor] {
        // None.
        []
    }

    /// No summary by default.
    public static var summary: String {
        // Empty string.
        ""
    }

    /// No Settings page by default; its group still lists the switch.
    public static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // None.
        nil
    }

    /// Most features change nothing outside the app's own things.
    public static func undoOutsideChanges(places: AppPlaces, settings: SettingsStore) async -> [String] {
        // Nothing to take back.
        []
    }

    /// Most features work by themselves, or have a tab.
    public static var startButton: StartButton? {
        // None.
        nil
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
    /// Whether `stop()` is called because the app quits rather than because the feature was switched
    /// off. Only for the rare thing that should outlive the app, like a charge limit; everything else
    /// stops the same way either time. The registry sets it.
    public var isQuitting = false
    /// Where tabs are registered.
    private let tabs: TabRegistry
    /// Where header buttons are registered.
    private let buttons: HeaderButtonRegistry
    /// Where status items beside the notch are posted.
    private let status: StatusRegistry
    /// Where live activities and popups are posted.
    private let activities: ActivityCenter
    /// Ledger tokens for posted activities, by activity ID, so hiding one releases its token.
    private var activityTokens: [String: ResourceLedger.Token] = [:]
    /// The cards running features offer to the Home tab (HOME-02). Add cards with
    /// `addHomeCard(_:)`; the Home feature reads the registry to lay them out.
    public let homeCards: HomeCardRegistry
    /// Every command the palette, knocks and the wheel can run. Offer your own with `addCommands(_:)`.
    public let commands: CommandRegistry
    /// Whether the screen is locked, and the way onto the lock screen.
    public let screenLock: ScreenLock
    /// What running features let the lock screen, the desktop widgets and the pet show. Offer your own
    /// with `offerGlance(_:_:)`.
    public let glances: GlanceCenter

    /// Creates a context.
    /// - Parameters:
    ///   - featureID: The feature it belongs to.
    ///   - settings: The shared settings store.
    ///   - permissions: The shared permissions center.
    ///   - tabs: The shared tab registry.
    ///   - buttons: The shared header-button registry.
    ///   - status: The shared status registry.
    ///   - activities: The shared activity center.
    ///   - homeCards: The shared Home card registry.
    ///   - commands: The shared command registry.
    ///   - screenLock: Whether the screen is locked.
    ///   - glances: What features let the widgets show.
    public init(
        featureID: FeatureID,
        settings: SettingsStore,
        permissions: PermissionsCenter,
        tabs: TabRegistry,
        buttons: HeaderButtonRegistry = HeaderButtonRegistry(),
        status: StatusRegistry = StatusRegistry(),
        activities: ActivityCenter = ActivityCenter(),
        homeCards: HomeCardRegistry = HomeCardRegistry(),
        commands: CommandRegistry = CommandRegistry(),
        screenLock: ScreenLock = .inert(),
        glances: GlanceCenter = GlanceCenter()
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
        // Share the activity center.
        self.activities = activities
        // Share the Home card registry.
        self.homeCards = homeCards
        // Share the command registry.
        self.commands = commands
        // Share the lock state.
        self.screenLock = screenLock
        // Share what the widgets show.
        self.glances = glances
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
    /// The user still chooses whether it shows, in Settings → Tabs. A feature that shows nothing until this button
    /// is clicked names it in `startButton`, or people turn the feature on and see nothing at all.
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

    /// Posts a live activity on the closed island, or updates the one with the same ID (CORE-09).
    /// It's removed by `hideActivity(id:)` or automatically when the feature stops.
    /// - Parameter activity: The activity.
    public func showActivity(_ activity: LiveActivity) {
        // Post or update it.
        activities.set(activity)
        // Already tracked: the existing token still removes it.
        guard activityTokens[activity.id] == nil else { return }
        // Removing it is the release.
        activityTokens[activity.id] = resources.track(.registration) { [activities, weak self] in
            // Take it off the island.
            activities.remove(id: activity.id)
            // Forget the token.
            self?.activityTokens[activity.id] = nil
        }
    }

    /// Takes a live activity off the closed island; unknown IDs are ignored.
    /// - Parameter id: The activity's ID.
    public func hideActivity(id: String) {
        // Releasing the token removes the activity and forgets the token.
        if let token = activityTokens[id] { resources.release(token) }
    }

    /// Whether one of this feature's activities is posted.
    /// - Parameter id: The activity's ID.
    public func isShowingActivity(id: String) -> Bool {
        // Tracked tokens are exactly the posted activities.
        activityTokens[id] != nil
    }

    /// Whether an activity is posted by any feature.
    /// - Parameter id: The activity's ID.
    public func isActivityPosted(id: String) -> Bool {
        // Everyone's.
        activities.activity(id: id) != nil
    }

    /// Shows a short popup over the closed island (a track change, a HUD), on the display with the
    /// pointer unless the user chose every display.
    /// - Parameter popup: What to show.
    public func showPopup(_ popup: IslandPopup) {
        // Hand it to the displays.
        activities.post(popup)
    }

    /// Whether the level after a volume or brightness key would be seen on an island, for a feature that keeps such
    /// keys from macOS: ask it for every key, on whichever thread the key arrives, and pass the key on if not. For a
    /// feature that hides banners there's `bannerHandover`.
    public var islandReach: IslandReach {
        // The displays keep it current.
        activities.islandReach
    }

    /// Decides who shows the news of a macOS banner, an island or macOS, for a feature that hides such banners.
    public var bannerHandover: BannerHandover {
        // One for all features.
        activities.bannerHandover
    }

    /// Runs `handler` when a banner on screen may have to be hidden or shown again, until the feature stops.
    /// - Parameter handler: Has the bridge look again, by setting the feature's rule once more.
    /// - Returns: A ledger token, to stop early.
    @discardableResult
    public func onBannerHandoverChange(perform handler: @escaping @MainActor () -> Void) -> ResourceLedger.Token {
        // Subscribe, and let the ledger cancel it on stop.
        resources.own(activities.bannerHandover.onChange(perform: handler))
    }

    /// Takes a popup down before its time, e.g. after a button on its card was used. One that's kept for later doesn't
    /// come any more.
    /// - Parameter id: The popup's identity.
    public func dismissPopup(id: UUID) {
        // Hand it to the displays.
        activities.dismissPopup(id: id)
    }

    /// Plays the user's sound for a kind of news, for news that isn't a popup (a ringing call).
    /// Popups with an `alert` kind play theirs by themselves.
    /// - Parameter kind: The kind.
    public func playAlertSound(_ kind: AlertKind) {
        // To whoever has the sounds.
        activities.alertSoundHandler?(kind)
    }

    /// Receives every request for an alert sound; removed when the feature stops.
    /// - Parameter play: Plays the sound for a kind of news.
    /// - Returns: A ledger token, to stop early.
    @discardableResult
    public func onAlertSound(_ play: @escaping @MainActor (AlertKind) -> Void) -> ResourceLedger.Token {
        // Install it.
        activities.alertSoundHandler = play
        // Removing it is the release.
        return resources.track(.registration) { [activities] in activities.alertSoundHandler = nil }
    }

    /// Keeps popups off the island for a while; removed when the feature stops. One feature at a time: popups held
    /// during a Focus use this.
    /// - Parameter hold: Which popups wait, and what happens to them.
    /// - Returns: A ledger token, to let popups through again early.
    @discardableResult
    public func holdPopups(_ hold: PopupHold) -> ResourceLedger.Token {
        // Install it.
        activities.popupHold = hold
        // Removing it is the release.
        return resources.track(.registration) { [activities] in activities.popupHold = nil }
    }

    /// Whether popups that matter this much are kept for later right now, instead of being shown.
    /// - Parameter importance: How much they matter.
    public func holdsPopups(_ importance: PopupImportance) -> Bool {
        // Nobody holds any most of the time.
        activities.popupHold?.holds(importance) ?? false
    }

    /// Opens the island under the pointer on one of this feature's tabs (copy twice to open,
    /// a file dragged onto the island). Unlike the tab's shortcut it never closes the island.
    /// - Parameters:
    ///   - tabID: The tab.
    ///   - takesTyping: Give the tab the keyboard at once, for tabs that are a text field.
    public func openTab(_ tabID: String, takesTyping: Bool = false) {
        // Hand it to the displays.
        activities.requestOpenTab(tabID)
        // Then the keyboard.
        if takesTyping { activities.requestTyping() }
    }

    /// Makes ⌘K run something while the island is open; removed when the feature stops.
    /// - Parameter handler: What ⌘K does.
    /// - Returns: A ledger token, to give ⌘K back early.
    @discardableResult
    public func onPaletteKey(_ handler: @escaping @MainActor () -> Void) -> ResourceLedger.Token {
        // Install it.
        activities.paletteKeyHandler = handler
        // Removing it is the release.
        return resources.track(.registration) { [activities] in activities.paletteKeyHandler = nil }
    }

    /// Opens the settings window.
    /// - Parameter place: A page, with a row after a "#" if there's one to point at: "island#openOnHover".
    public func openSettings(_ place: String) {
        // Hand it to the app, when there is one.
        activities.settingsHandler?(place)
    }

    /// Closes the island under the pointer, e.g. after pasting from it so the result shows.
    public func closeIsland() {
        // Hand it to the displays.
        activities.requestCloseIsland()
    }

    /// Makes files dragged onto the island land in this feature (FILE-01); removed automatically
    /// when the feature stops.
    /// - Parameter target: The tab to open while dragging and what to do with dropped files.
    /// - Returns: A ledger token, to remove the target early.
    @discardableResult
    public func setFileDropTarget(_ target: IslandFileDropTarget) -> ResourceLedger.Token {
        // Install it.
        activities.setFileDropTarget(target)
        // Removing it is the release.
        return resources.track(.registration) { [activities] in
            // Only if it's still ours.
            activities.removeFileDropTarget(tabID: target.tabID)
        }
    }

    /// Marks one of this feature's tabs as the current activity, or clears it (CORE-06).
    /// - Parameter tabID: The tab, or nil when the activity ended.
    public func setActivityTab(_ tabID: String?) {
        // Forward to the registry.
        tabs.setActivityTab(tabID)
    }

    /// Clears the current-activity mark if it's still on this tab; another feature's mark stays.
    /// - Parameter tabID: The tab whose activity ended.
    public func clearActivityTab(_ tabID: String) {
        // Forward to the registry.
        tabs.clearActivityTab(tabID)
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
