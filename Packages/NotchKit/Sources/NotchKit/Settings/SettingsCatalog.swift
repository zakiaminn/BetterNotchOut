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
    /// Whether it waits under "More options", because most people never need it. Every row says so itself, so no list
    /// has to know them. The feature's own switch, whatever it can't work without, and what warns or undoes stay out.
    public let isMore: Bool
    /// Builds the row's control.
    public let content: @MainActor () -> AnyView
    /// Whether the row only stands for the page that has its ID, and leads there. The search and the palette leave it
    /// out, because they find that page itself.
    var isLink = false

    /// Creates a row.
    /// - Parameters:
    ///   - id: Stable key.
    ///   - title: Label, also used for search.
    ///   - section: Group heading.
    ///   - keywords: Extra search words.
    ///   - isMore: Whether it waits under "More options".
    ///   - content: Builds the control.
    public init(
        id: String,
        title: String,
        section: String? = nil,
        keywords: [String] = [],
        isMore: Bool = false,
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
        // Store where it waits.
        self.isMore = isMore
        // Erase the view type so rows from different pages fit together.
        self.content = { AnyView(content()) }
    }

    /// A row that leads to another page and has its name and its ID.
    /// - Parameters:
    ///   - page: The page.
    ///   - section: Group heading.
    @MainActor
    static func link(to page: SettingsPage, section: String) -> SettingsRow {
        // Its symbol, its name and an arrow.
        var row = SettingsRow(id: page.id, title: page.title, section: section) { PageLinkRow(page: page) }
        // The search finds the page itself.
        row.isLink = true
        // Ready.
        return row
    }
}

/// One page in Settings: in the sidebar, or listed on another page.
public struct SettingsPage: Identifiable {
    /// Stable key, e.g. "general".
    public let id: String
    /// What it's called.
    public let title: String
    /// Its SF Symbol.
    public let systemImage: String
    /// Its position; lower comes first.
    public let order: Int
    /// The page's rows, in display order.
    public let rows: [SettingsRow]
    /// How the names of the settings on this page begin, for "Restore Defaults"; empty where there's nothing to
    /// restore. A feature's page gets its feature's own by itself.
    public internal(set) var settingPrefixes: [String]
    /// The header buttons that features are started with, if this page decides whether they're on the island. They
    /// belong to what's turned on, so "Restore Defaults" doesn't take them away.
    var startButtons: [String] = []
    /// The page that lists this one, where its way back leads; nil for a page in the sidebar. The app sets it, so a
    /// feature's page doesn't have to know where it ends up.
    var parentID: String?
    /// The heading above it in the sidebar; nil for the pages that come first.
    var heading: String?
    /// The color behind its symbol.
    var tint = Color(nsColor: .systemGray)
    /// Draws the page's sections instead of `rows`, for one whose rows change while it's open. `rows` stays empty then.
    var liveContent: (@MainActor () -> AnyView)?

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

    /// The page with another color behind its symbol.
    /// - Parameter tint: The color.
    func tinted(_ tint: Color) -> SettingsPage {
        // Changed below.
        var page = self
        // The color.
        page.tint = tint
        // Ready.
        return page
    }

    /// What shows as soon as the page opens, by heading.
    var firstSections: [SettingsSection] {
        // Everything that doesn't wait.
        Self.sections(of: rows.filter { !$0.isMore })
    }

    /// What waits under "More options", by heading; empty on a short page.
    var moreSections: [SettingsSection] {
        // The rest.
        Self.sections(of: rows.filter(\.isMore))
    }

    /// Whether a row waits under "More options".
    /// - Parameter rowID: The row's ID, if there's one.
    func isMore(_ rowID: String?) -> Bool {
        // Not on this page, or not hidden.
        rows.contains { $0.id == rowID && $0.isMore }
    }

    /// Rows grouped by heading, in the order the headings first appear. Each heading is there once, also when its rows
    /// aren't next to each other. Rows without one stay where they are.
    /// - Parameter rows: The rows, in display order.
    static func sections(of rows: [SettingsRow]) -> [SettingsSection] {
        // Groups built so far.
        var groups: [SettingsSection] = []
        // Walk the rows in order.
        for row in rows {
            // The group with its heading; without a heading, only the one right before.
            let index =
                row.section == nil
                ? groups.indices.last.flatMap { groups[$0].title == nil ? $0 : nil }
                : groups.firstIndex { $0.title == row.section }
            // Append to it.
            if let index {
                // Same group.
                groups[index].rows.append(row)
            } else {
                // A new group.
                groups.append(SettingsSection(title: row.section, rows: [row]))
            }
        }
        // Hand back the groups.
        return groups
    }
}

/// Some rows of a page under one heading.
struct SettingsSection {
    /// The heading, or nil for rows without one.
    let title: String?
    /// The rows, in display order.
    var rows: [SettingsRow]
}

/// Every Settings page, and search across all of their rows (APP-01).
///
/// The core registers its pages at launch; later milestones register their own pages from their
/// own files, so the Settings window never needs a central list. Only a few of them are in the sidebar; the others are
/// listed on one of those (`SettingsPage.parentID`).
@MainActor
@Observable
public final class SettingsCatalog {
    /// All pages, also those that aren't in the sidebar.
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
        // Keep their order.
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

    /// The pages in the sidebar, under their headings. One whose parent doesn't exist is there too, so that no page can
    /// ever get lost.
    var sidebar: [(heading: String?, pages: [SettingsPage])] {
        // Groups built so far.
        var groups: [(heading: String?, pages: [SettingsPage])] = []
        // Those without a parent.
        for page in pages where parent(of: page.id) == nil {
            // Under the same heading as the one before.
            if let last = groups.indices.last, groups[last].heading == page.heading {
                // Same group.
                groups[last].pages.append(page)
            } else {
                // A new group.
                groups.append((heading: page.heading, pages: [page]))
            }
        }
        // Hand back the groups.
        return groups
    }

    /// The page that lists another one, if that one isn't in the sidebar.
    /// - Parameter id: The page's key.
    func parent(of id: String) -> SettingsPage? {
        // Where it says it belongs, if that's there.
        page(id: id)?.parentID.flatMap(page(id:))
    }

    /// The page in the sidebar that a page belongs to: itself, or the one that leads to it.
    /// - Parameter id: The page's key.
    func sidebarPage(for id: String) -> SettingsPage? {
        // From here.
        guard var found = page(id: id) else { return nil }
        // Up, but never in circles.
        for _ in 0..<pages.count {
            // Until there's nothing above it.
            guard let above = parent(of: found.id) else { break }
            // One up.
            found = above
        }
        // The top.
        return found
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
