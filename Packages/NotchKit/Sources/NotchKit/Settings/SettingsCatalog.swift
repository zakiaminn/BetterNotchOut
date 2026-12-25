// Foundation provides string folding for search.
import Foundation
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides AnyView.
import SwiftUI

/// One row in a Settings page: a control plus the words it can be found by.
public struct SettingsRow: Identifiable {
    /// Stable key, unique within its page.
    public let id: String
    /// The row's label; searched.
    public let title: String
    /// The group heading it sits under, or nil for the page's first, untitled group.
    public let section: String?
    /// Extra search words (synonyms, the setting's old name…).
    public let keywords: [String]
    /// Builds the row's control.
    public let content: @MainActor () -> AnyView

    /// Creates a row.
    /// - Parameters:
    ///   - id: Stable key.
    ///   - title: Label, also used for search.
    ///   - section: Group heading.
    ///   - keywords: Extra search words.
    ///   - content: Builds the control.
    public init(
        id: String,
        title: String,
        section: String? = nil,
        keywords: [String] = [],
        @ViewBuilder content: @escaping @MainActor () -> some View
    ) {
        // Store the key.
        self.id = id
        // Store the label.
        self.title = title
        // Store the heading.
        self.section = section
        // Store the search words.
        self.keywords = keywords
        // Erase the view type so rows from different pages fit together.
        self.content = { AnyView(content()) }
    }
}

/// One page in the Settings sidebar.
public struct SettingsPage: Identifiable {
    /// Stable key, e.g. "general".
    public let id: String
    /// Sidebar label.
    public let title: String
    /// SF Symbol for the sidebar.
    public let systemImage: String
    /// Sidebar position; lower comes first.
    public let order: Int
    /// The page's rows, in display order.
    public let rows: [SettingsRow]
    /// How the names of the settings on this page begin, for "Restore Defaults"; empty where there's nothing to
    /// restore. A feature's page gets its feature's own by itself.
    public internal(set) var settingPrefixes: [String]
    /// The header buttons that features are started with, if this page decides whether they're on the island. They
    /// belong to what's turned on, so "Restore Defaults" doesn't take them away.
    var startButtons: [String] = []

    /// Creates a page.
    /// - Parameters:
    ///   - id: Stable key.
    ///   - title: Sidebar label.
    ///   - systemImage: SF Symbol.
    ///   - order: Sidebar position.
    ///   - rows: Rows in display order.
    ///   - settingPrefixes: How the names of its settings begin, for "Restore Defaults".
    public init(
        id: String, title: String, systemImage: String, order: Int, rows: [SettingsRow], settingPrefixes: [String] = []
    ) {
        // Store the key.
        self.id = id
        // Store the label.
        self.title = title
        // Store the icon.
        self.systemImage = systemImage
        // Store the position.
        self.order = order
        // Store the rows.
        self.rows = rows
        // Store the prefixes.
        self.settingPrefixes = settingPrefixes
    }

    /// The rows grouped by section, in the order sections first appear.
    public var sections: [(title: String?, rows: [SettingsRow])] {
        // Groups built so far.
        var groups: [(title: String?, rows: [SettingsRow])] = []
        // Walk the rows in order.
        for row in rows {
            // Append to the last group if it has the same heading.
            if let last = groups.indices.last, groups[last].title == row.section {
                // Same group.
                groups[last].rows.append(row)
            } else {
                // A new group.
                groups.append((title: row.section, rows: [row]))
            }
        }
        // Hand back the groups.
        return groups
    }
}

/// Every Settings page, and search across all of their rows (APP-01).
///
/// The core registers its pages at launch; later milestones register their own pages from their
/// own files, so the Settings window never needs a central list.
@MainActor
@Observable
public final class SettingsCatalog {
    /// Pages in sidebar order.
    public private(set) var pages: [SettingsPage] = []
    /// What the search looks through: made when the window opens, and again only after
    /// another page came in.
    @ObservationIgnored private var index: SettingsSearchIndex?
    /// How often it was made, for the tests.
    @ObservationIgnored private(set) var indexCount = 0

    /// Creates an empty catalog.
    public init() {}

    /// Adds a page, replacing any page with the same ID.
    /// - Parameter page: The page to add.
    public func register(_ page: SettingsPage) {
        // Drop an older page with the same ID.
        pages.removeAll { $0.id == page.id }
        // Add the new one.
        pages.append(page)
        // Keep sidebar order.
        pages.sort { ($0.order, $0.title) < ($1.order, $1.title) }
        // The next search has to know it.
        index = nil
    }

    /// The page with an ID, if registered.
    /// - Parameter id: The page's key.
    public func page(id: String) -> SettingsPage? {
        // Linear search; there are a few dozen pages at most.
        pages.first { $0.id == id }
    }

    /// The rows and pages that have every word of `query`, the best first. An empty query finds nothing.
    ///
    /// It never builds a row's control.
    /// - Parameter query: What the user typed.
    public func search(_ query: String) -> [SettingsSearchHit] {
        // Read every time, so results on screen follow a page that comes in.
        let pages = pages
        // From an earlier search, or made now.
        let index = index ?? makeIndex(of: pages)
        // Look.
        return index.search(query)
    }

    /// Gets ready for the first search.
    func prepareSearch() {
        // Only if nobody has searched yet.
        if index == nil { _ = makeIndex(of: pages) }
    }

    /// Folds everything the pages can be found by, for this search and all later ones.
    /// - Parameter pages: The pages.
    private func makeIndex(of pages: [SettingsPage]) -> SettingsSearchIndex {
        // Once.
        let made = SettingsSearchIndex(pages: pages)
        // Kept.
        index = made
        // Counted.
        indexCount += 1
        // Ready.
        return made
    }

    /// Lowercases and strips accents and width differences, so "Délai" finds "delai".
    /// - Parameter text: Any text.
    nonisolated static func fold(_ text: String) -> String {
        // Fold case, diacritics and width for the user's locale.
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }
}
