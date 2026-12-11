/// How the available tabs are arranged: which sit in the tab bar, which are in All Tools and
/// which moved to the menu bar (CORE-07). Pure, so every rule is unit-tested.
public struct TabArrangement {
    /// The ID of the built-in All Tools tab, which lists every tab not in the bar.
    public static let allToolsID = "core.allTools"

    /// Every tab still in the island, in the user's order.
    public let ordered: [IslandTab]
    /// The tabs shown in the tab bar, in order.
    public let bar: [IslandTab]
    /// The tabs reached through All Tools.
    public let allTools: [IslandTab]
    /// The tabs moved to the menu bar.
    public let menuBar: [IslandTab]

    /// Arranges tabs.
    /// - Parameters:
    ///   - tabs: The registered tabs, in their default order.
    ///   - order: The user's order; tabs not listed follow in their default order.
    ///   - unfavorited: Tabs the user moved into All Tools.
    ///   - menuBar: Tabs the user moved to the menu bar.
    ///   - onlyIDs: When non-nil and non-empty, only these tabs may sit in the bar (minimal layout).
    ///   - barCapacity: The most tabs the bar fits; the rest overflow into All Tools.
    public init(
        tabs: [IslandTab],
        order: [String],
        unfavorited: [String],
        menuBar: [String],
        onlyIDs: [String]? = nil,
        barCapacity: Int = .max
    ) {
        // Each tab's position in the user's order; unlisted tabs get no entry.
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        // Listed tabs first in the user's order, then the rest in their default order (a stable sort).
        let sorted = tabs.enumerated().sorted { lhs, rhs in
            // Unlisted tabs rank after every listed one.
            let left = rank[lhs.element.id] ?? Int.max
            // Same for the right-hand tab.
            let right = rank[rhs.element.id] ?? Int.max
            // Equal ranks keep the registry's order.
            return left != right ? left < right : lhs.offset < rhs.offset
        }
        // Drop the enumeration.
        .map(\.element)
        // Menu-bar tabs leave the island.
        let menuBarSet = Set(menuBar)
        // The tabs that moved to the menu bar, in order.
        self.menuBar = sorted.filter { menuBarSet.contains($0.id) }
        // Everything else stays in the island.
        let inIsland = sorted.filter { !menuBarSet.contains($0.id) }
        // Remember the island's tabs.
        self.ordered = inIsland
        // Favorites are every island tab the user didn't move out.
        let unfavoritedSet = Set(unfavorited)
        // The minimal layout's own list, if it has one.
        let onlySet = onlyIDs.flatMap { $0.isEmpty ? nil : Set($0) }
        // Candidates for the bar, in order.
        let favorites = inIsland.filter { tab in
            // Not moved out, and allowed by the minimal list if there is one.
            !unfavoritedSet.contains(tab.id) && (onlySet?.contains(tab.id) ?? true)
        }
        // Whether something will have to live in All Tools, which then takes a bar slot itself.
        let needsAllTools = favorites.count < inIsland.count || favorites.count > barCapacity
        // Room for favorites after All Tools' own button.
        let room = max(0, needsAllTools ? barCapacity - 1 : barCapacity)
        // The bar holds as many favorites as fit.
        self.bar = Array(favorites.prefix(room))
        // Everything not in the bar is in All Tools.
        let barIDs = Set(bar.map(\.id))
        // Keep the island order.
        self.allTools = inIsland.filter { !barIDs.contains($0.id) }
    }

    /// Whether the All Tools button shows.
    public var showsAllTools: Bool {
        // Only when it has something in it.
        !allTools.isEmpty
    }

    /// The tab IDs keyboard and swipe navigation steps through: the bar, then All Tools.
    public var navigableIDs: [String] {
        // Bar tabs in order.
        var ids = bar.map(\.id)
        // All Tools last, when it shows.
        if showsAllTools { ids.append(Self.allToolsID) }
        // Hand them back.
        return ids
    }
}
