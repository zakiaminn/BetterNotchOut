// AppKit provides icons.
import AppKit
// NotchKit provides the app directory.
import NotchKit
// Observation provides the @Observable macro.
import Observation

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
    /// The ones macOS is showing now, whose buttons work.
    var onScreen: Set<String> = []
    /// How many lists are on screen.
    @ObservationIgnored private var visibleLists = 0
    /// Names and icons.
    @ObservationIgnored let apps: any AppDirectory
    /// Called after `unread` changed.
    @ObservationIgnored var onUnreadChange: @MainActor () -> Void = {}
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

    /// Adds a notification, or fills in what a known one lacks.
    /// - Parameters:
    ///   - item: The notification.
    ///   - isOld: It came before the feature started, so it isn't unread.
    /// - Returns: Whether it's new.
    @discardableResult
    func add(_ item: MirroredNotification, isOld: Bool = false) -> Bool {
        // Known, from the banner or from macOS's list.
        if let index = items.firstIndex(where: { $0.isSame(as: item) }) {
            // The list knows the app for sure.
            if let bundleID = item.bundleID { items[index].bundleID = bundleID }
            // The banner knows the buttons.
            if !item.actions.isEmpty { items[index].actions = item.actions }
            // Nothing new.
            return false
        }
        // By time, newest first.
        items.insert(item, at: items.firstIndex { $0.date <= item.date } ?? items.endIndex)
        // The oldest make room.
        if items.count > Self.limit { items.removeLast(items.count - Self.limit) }
        // Not looked at yet.
        if !isOld, visibleLists == 0 { setUnread(unread + 1) }
        // New.
        return true
    }

    /// Takes one off the list.
    /// - Parameter item: The notification.
    func remove(_ item: MirroredNotification) {
        // Gone.
        items.removeAll { $0.id == item.id }
        // There can't be more unread than there are.
        setUnread(min(unread, items.count))
    }

    /// Empties the list.
    func clear() {
        // Gone.
        items = []
        // Nothing left to read.
        setUnread(0)
    }

    /// A list came on screen.
    func listAppeared() {
        // Counted.
        visibleLists += 1
        // Looked at.
        setUnread(0)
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

    /// Changes the unread number.
    /// - Parameter count: The new one.
    private func setUnread(_ count: Int) {
        // Only on change.
        guard count != unread else { return }
        // Changed.
        unread = count
        // The badge follows.
        onUnreadChange()
    }
}
