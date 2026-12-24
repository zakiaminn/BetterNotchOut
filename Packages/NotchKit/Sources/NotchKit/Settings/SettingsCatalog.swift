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

    /// Whether every term in `terms` appears in this row's title, keywords, section or page title.
    /// - Parameters:
    ///   - terms: Folded (lowercased, accent-stripped) search terms.
    ///   - pageTitle: The page's title, so "island delay" finds rows on the Island page.
    func matches(_ terms: [String], pageTitle: String) -> Bool {
        // Everything this row can be found by, folded the same way as the terms.
        let haystack = SettingsCatalog.fold(([title, section ?? "", pageTitle] + keywords).joined(separator: " "))
        // Every term must appear somewhere.
        return terms.allSatisfy { haystack.contains($0) }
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

/// The rows on one page that matched a search.
public struct SettingsSearchResult: Identifiable {
    /// The page.
    public let page: SettingsPage
    /// Its matching rows, in page order.
    public let rows: [SettingsRow]

    /// Results are identified by their page.
    public var id: String {
        // One result per page.
        page.id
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
    }

    /// The page with an ID, if registered.
    /// - Parameter id: The page's key.
    public func page(id: String) -> SettingsPage? {
        // Linear search; there are a few dozen pages at most.
        pages.first { $0.id == id }
    }

    /// Rows matching every word of `query`, grouped by page. An empty query matches nothing.
    /// - Parameter query: What the user typed.
    public func search(_ query: String) -> [SettingsSearchResult] {
        // Split into folded words.
        let terms = Self.fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        // Nothing typed, nothing found.
        guard !terms.isEmpty else { return [] }
        // Keep pages with at least one matching row.
        return pages.compactMap { page in
            // Rows on this page that match.
            let rows = page.rows.filter { $0.matches(terms, pageTitle: page.title) }
            // Skip pages without matches.
            return rows.isEmpty ? nil : SettingsSearchResult(page: page, rows: rows)
        }
    }

    /// Lowercases and strips accents and width differences, so "Délai" finds "delai".
    /// - Parameter text: Any text.
    nonisolated static func fold(_ text: String) -> String {
        // Fold case, diacritics and width for the user's locale.
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }
}
