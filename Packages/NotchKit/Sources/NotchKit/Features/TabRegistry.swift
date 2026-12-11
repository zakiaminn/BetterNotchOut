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
    /// Builds the tab's content. Called only while the tab is visible.
    public let content: @MainActor () -> AnyView

    /// Creates a tab.
    /// - Parameters:
    ///   - id: Stable key.
    ///   - title: Label.
    ///   - systemImage: SF Symbol name.
    ///   - order: Sort position.
    ///   - content: Builds the tab's view.
    public init(
        id: String,
        title: String,
        systemImage: String,
        order: Int = 100,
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

    /// Creates an empty registry.
    public init() {}

    /// Adds a tab, replacing any tab with the same ID.
    /// - Parameter tab: The tab to add.
    public func add(_ tab: IslandTab) {
        // Drop an older tab with the same ID.
        tabs.removeAll { $0.id == tab.id }
        // Add the new one.
        tabs.append(tab)
        // Keep the bar in a stable order.
        tabs.sort { ($0.order, $0.title) < ($1.order, $1.title) }
    }

    /// Removes a tab by ID; unknown IDs are ignored.
    /// - Parameter id: The tab to remove.
    public func remove(id: String) {
        // Filter it out.
        tabs.removeAll { $0.id == id }
    }
}
