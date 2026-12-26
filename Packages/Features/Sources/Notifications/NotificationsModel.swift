// AppKit provides icons.
import AppKit
// NotchKit provides the app directory.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SystemBridge provides the entries of macOS's list.
import SystemBridge

/// The notifications the tab, the card and the popups show.
@MainActor
@Observable
final class NotificationsModel {
    /// How many are kept.
    static let limit = 100

    /// The notifications, newest first.
    private(set) var items: [MirroredNotification] = []
    /// How many came since the list was last looked at.
    private(set) var unread = 0
    /// Which ones those are.
    @ObservationIgnored private var unreadIDs: Set<String> = []
    /// The last look at macOS's list; nil until it was read.
    @ObservationIgnored var lastLook: NotificationLook?
    /// What the user removed or cleared.
    @ObservationIgnored private var removed = RemovedNotifications()
    /// Banners that were on screen before, by identifier.
    @ObservationIgnored private var seenBanners: Set<String> = []
    /// The ones macOS is showing now, whose buttons work.
    var onScreen: Set<String> = []
    /// How many lists are on screen.
    @ObservationIgnored private var visibleLists = 0
    /// Names and icons.
    @ObservationIgnored let apps: any AppDirectory
    /// Called after `unread` changed.
    @ObservationIgnored var onUnreadChange: @MainActor () -> Void = {}
    /// Called with the text to store after `removed` may have changed; nil when there's nothing to store.
    @ObservationIgnored var onRemovedChange: @MainActor (String?) -> Void = { _ in }
    /// Opens a notification.
    @ObservationIgnored var onOpen: @MainActor (MirroredNotification) -> Void = { _ in }
    /// Uses one of a notification's buttons.
    @ObservationIgnored var onAction: @MainActor (MirroredNotification, String) -> Void = { _, _ in }
    /// Closes a notification macOS is showing.
    @ObservationIgnored var onClose: @MainActor (MirroredNotification) -> Void = { _ in }

    /// Creates an empty list.
    /// - Parameter apps: Names and icons.
    init(apps: any AppDirectory) {
        // Kept.
        self.apps = apps
    }

    /// Adds a notification, or fills in what a known one lacks. One that macOS renewed takes the
    /// earlier one's place, so it's listed once and never counts more than once. What the user removed stays
    /// away, until macOS shows a banner for it again.
    /// - Parameters:
    ///   - item: The notification.
    ///   - isOld: It came before the feature started, so it isn't unread.
    /// - Returns: Whether it's new, or came once more.
    @discardableResult
    func add(_ item: MirroredNotification, isOld: Bool = false) -> Bool {
        // Counted while nobody looks, unless the app wanted no banner for it: then nobody missed anything.
        let counts = !isOld && !item.isQuiet && visibleLists == 0
        // A banner that's on screen for the first time is always news.
        let isNewBanner = item.listID == nil && seenBanners.insert(item.id).inserted
        // Known, from the banner or from macOS's list.
        var known = items.firstIndex { $0.id == item.id }
        // By the same words only when its own identifier says nothing, not even that it was removed.
        if known == nil, !removed.has(item) { known = items.firstIndex { $0.isSame(as: item) } }
        // One of the list.
        if let index = known {
            // What the other side knows.
            fillIn(index, from: item)
            // Listed as quiet, and here's its own banner all the same.
            let hasBannerAfterAll = items[index].isQuiet && item.listID == nil && items[index].id == item.id
            // Not quiet, whatever the app asked for.
            if hasBannerAfterAll { items[index].isQuiet = false }
            // The earlier one leaves, now that the list has told whose renewal this is.
            replaceEarlier(with: items[index], counts: hasBannerAfterAll && counts)
            // Nothing new.
            return false
        }
        // A banner that's still on screen left the list since, and an entry may be one the user removed.
        if item.listID == nil ? !isNewBanner : removed.keepsAway(item) { return false }
        // What it renews leaves.
        replaceEarlier(with: item, counts: counts)
        // By time, newest first.
        items.insert(item, at: items.firstIndex { $0.date <= item.date } ?? items.endIndex)
        // The oldest make room.
        if items.count > Self.limit { items.removeLast(items.count - Self.limit) }
        // New.
        return true
    }

    /// Fills in what a known notification lacks.
    /// - Parameters:
    ///   - index: Where it is.
    ///   - item: The same one, as its banner or macOS's list has it.
    private func fillIn(_ index: Int, from item: MirroredNotification) {
        // The list knows the app for sure.
        if let bundleID = item.bundleID { items[index].bundleID = bundleID }
        // The banner knows the buttons.
        if !item.actions.isEmpty { items[index].actions = item.actions }
        // From the list.
        if let listID = item.listID {
            // It knows its own identifier.
            items[index].listID = listID
            // Its number.
            items[index].number = item.number
            // And the request.
            items[index].requestID = item.requestID
        }
    }

    /// Takes out what a listed notification renews, and counts it.
    /// - Parameters:
    ///   - item: The notification.
    ///   - counts: Whether it's unread in any case; else only if the earlier one was.
    private func replaceEarlier(with item: MirroredNotification, counts: Bool) {
        // Listed again, so its next renewal is wanted too.
        removed.forget(item)
        // Usually none.
        let earlier = Set(items.filter(item.isRenewal).map(\.id))
        // Gone from the list.
        if !earlier.isEmpty { items.removeAll { earlier.contains($0.id) } }
        // Whether one of them wasn't looked at yet.
        let wasUnread = !unreadIDs.isDisjoint(with: earlier)
        // One for all of them.
        setUnread(unreadIDs.subtracting(earlier).union(counts || wasUnread ? [item.id] : []))
    }

    /// Takes one off the list for good. macOS's Notification Center keeps it.
    /// - Parameter item: The notification.
    func remove(_ item: MirroredNotification) {
        // As the list knows it by now.
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        // Gone, and remembered.
        removed.insert(items.remove(at: index))
        // Also after a restart.
        onRemovedChange(removed.stored)
        // Nor left to read.
        setUnread(unreadIDs.subtracting([item.id]))
    }

    /// Empties the list for good. macOS's Notification Center keeps everything.
    func clear() {
        // Everything macOS had at the last look; if it was never read, everything until now.
        removed.clear(items, after: lastLook ?? NotificationLook(number: .max, listID: "", date: Date()))
        // Also after a restart.
        onRemovedChange(removed.stored)
        // Gone.
        items = []
        // Nothing left to read.
        setUnread([])
    }

    /// Starts with an empty list.
    /// - Parameter stored: What an earlier run stored about removed notifications.
    func begin(removed stored: String) {
        // They stay away.
        removed = RemovedNotifications(stored: stored)
    }

    /// Forgets everything, without a word to the user's list of removed ones.
    func end() {
        // No notifications.
        items = []
        // Nothing left to read.
        setUnread([])
        // Nothing on screen.
        onScreen = []
        // Nor before.
        seenBanners = []
        // The next start reads macOS's list afresh.
        lastLook = nil
        // What's stored is read again then.
        removed = RemovedNotifications()
    }

    /// Forgets what was removed once macOS doesn't have it any more either.
    /// - Parameter entries: The newest entries of macOS's list.
    func tidyRemoved(_ entries: [StoredNotification]) {
        // Only those that could come back.
        removed.tidy(entries)
        // Renewals may have come as well.
        onRemovedChange(removed.stored)
    }

    /// A list came on screen.
    func listAppeared() {
        // Counted.
        visibleLists += 1
        // Looked at.
        setUnread([])
    }

    /// A list left the screen.
    func listDisappeared() {
        // Counted.
        visibleLists = max(0, visibleLists - 1)
    }

    /// The app's icon, if it's known.
    /// - Parameter item: The notification.
    func icon(for item: MirroredNotification) -> NSImage? {
        // By bundle ID.
        item.bundleID.flatMap(apps.icon)
    }

    /// Changes what's unread, and with it the number.
    /// - Parameter ids: The ones not looked at yet.
    private func setUnread(_ ids: Set<String>) {
        // Kept, also when one took another's place.
        unreadIDs = ids
        // Only a new number is news.
        guard ids.count != unread else { return }
        // Changed.
        unread = ids.count
        // The badge follows.
        onUnreadChange()
    }
}
