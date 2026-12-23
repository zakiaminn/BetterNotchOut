// Foundation provides UUID.
import Foundation
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides AnyView.
import SwiftUI

/// One tab in the open island.
public struct IslandTab: Identifiable {
    /// Stable key, unique across features (prefix it with the feature ID).
    public let id: String
    /// The label shown in the tab bar.
    public let title: String
    /// SF Symbol name for the tab bar.
    public let systemImage: String
    /// Sort position; lower comes first.
    public let order: Int
    /// The content height the tab would like in the "dynamic height" panel mode (LOOK-06); nil
    /// uses the panel's height.
    public let preferredHeight: CGFloat?
    /// Whether every key belongs to the tab while it has the keyboard: Esc, ⌘K and the arrows as well.
    /// The island also stays open meanwhile. For a terminal, where Esc doesn't mean "close".
    public let takesAllKeys: Bool
    /// Builds the tab's content. Called only while the tab is visible.
    public let content: @MainActor () -> AnyView

    /// Creates a tab.
    /// - Parameters:
    ///   - id: Stable key.
    ///   - title: Label.
    ///   - systemImage: SF Symbol name.
    ///   - order: Sort position.
    ///   - preferredHeight: The content height wanted in dynamic-height mode.
    ///   - takesAllKeys: Whether Esc, ⌘K and the arrows belong to the tab while it has the keyboard.
    ///   - content: Builds the tab's view.
    public init(
        id: String,
        title: String,
        systemImage: String,
        order: Int = 100,
        preferredHeight: CGFloat? = nil,
        takesAllKeys: Bool = false,
        content: @escaping @MainActor () -> some View
    ) {
        // Store the key.
        self.id = id
        // Store the label.
        self.title = title
        // Store the icon.
        self.systemImage = systemImage
        // Store the position.
        self.order = order
        // Store the preferred height.
        self.preferredHeight = preferredHeight
        // Store what happens to the keys.
        self.takesAllKeys = takesAllKeys
        // Erase the view type so tabs from different features fit in one list.
        self.content = { AnyView(content()) }
    }
}

/// The tabs currently available in the open island, shared by every display.
@MainActor
@Observable
public final class TabRegistry {
    /// Visible tabs, sorted by order then title.
    public private(set) var tabs: [IslandTab] = []
    /// The tab of the activity happening now (Now Playing, a running timer), if a feature set one.
    /// "Open on current activity" (CORE-06) opens the island there.
    public private(set) var activityTabID: String?

    /// Handlers to run after the list of tabs changes, by subscription ID.
    @ObservationIgnored private var handlers: [UUID: @MainActor () -> Void] = [:]

    /// Creates an empty registry.
    public init() {}

    /// The tab with an ID, if registered.
    /// - Parameter id: The tab's key.
    public func tab(id: String) -> IslandTab? {
        // Linear search; there are a few dozen tabs at most.
        tabs.first { $0.id == id }
    }

    /// Marks a tab as the current activity's, or clears the mark with nil.
    /// - Parameter id: The tab, or nil when the activity ended.
    public func setActivityTab(_ id: String?) {
        // Only write real changes.
        if activityTabID != id { activityTabID = id }
    }

    /// Clears the current-activity mark only if it's still this tab, so one feature ending its
    /// activity doesn't take the mark from another that set it since.
    /// - Parameter id: The tab whose activity ended.
    public func clearActivityTab(_ id: String) {
        // Someone else's mark stays.
        if activityTabID == id { activityTabID = nil }
    }

    /// Calls `handler` after tabs are added or removed.
    /// - Parameter handler: Runs on the main actor.
    /// - Returns: A subscription; keep it and call `cancel()`.
    public func onChange(perform handler: @escaping @MainActor () -> Void) -> ChangeSubscription {
        // A unique ID for this subscription.
        let id = UUID()
        // Store the handler.
        handlers[id] = handler
        // The subscription removes exactly this handler.
        return ChangeSubscription { [weak self] in
            // Remove the handler if the registry is still alive.
            self?.handlers[id] = nil
        }
    }

    /// Runs every change handler.
    private func notifyChange() {
        // Each handler re-reads what it needs.
        for handler in handlers.values {
            // Run it.
            handler()
        }
    }

    /// Adds a tab, replacing any tab with the same ID.
    /// - Parameter tab: The tab to add.
    public func add(_ tab: IslandTab) {
        // Drop an older tab with the same ID.
        tabs.removeAll { $0.id == tab.id }
        // Add the new one.
        tabs.append(tab)
        // Keep the bar in a stable order.
        tabs.sort { ($0.order, $0.title) < ($1.order, $1.title) }
        // Tell subscribers.
        notifyChange()
    }

    /// Removes a tab by ID; unknown IDs are ignored.
    /// - Parameter id: The tab to remove.
    public func remove(id: String) {
        // Filter it out.
        tabs.removeAll { $0.id == id }
        // A removed tab can't be the activity's any more.
        if activityTabID == id { activityTabID = nil }
        // Tell subscribers.
        notifyChange()
    }
}
