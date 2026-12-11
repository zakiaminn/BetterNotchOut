// SwiftUI provides the view types.
import SwiftUI

/// The Settings window: a sidebar of pages with a search field, and the selected page (or the
/// search results) on the right (APP-01 shell).
struct SettingsRootView: View {
    /// The pages.
    let catalog: SettingsCatalog
    /// Selected page and search text.
    @Bindable var navigation: SettingsNavigation

    /// Sidebar plus detail.
    var body: some View {
        // The standard two-column layout.
        NavigationSplitView {
            // One row per page.
            List(selection: $navigation.selectedPageID) {
                // Each page.
                ForEach(catalog.pages) { page in
                    // Icon and title.
                    Label(page.title, systemImage: page.systemImage)
                        // Selection key.
                        .tag(page.id)
                }
            }
            // Sidebar width.
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            // Typing in the search field replaces the page with results.
            if navigation.query.trimmingCharacters(in: .whitespaces).isEmpty {
                // The selected page.
                if let page = navigation.selectedPageID.flatMap(catalog.page(id:)) {
                    // Its form.
                    SettingsPageView(page: page)
                } else {
                    // Nothing selected (only if there are no pages at all).
                    Text("Choose a page", bundle: .module)
                        // Dimmed.
                        .foregroundStyle(.secondary)
                }
            } else {
                // Matching rows from every page.
                SettingsSearchResultsView(catalog: catalog, navigation: navigation)
            }
        }
        // The search field at the top of the sidebar.
        .searchable(text: $navigation.query, placement: .sidebar, prompt: Text("Search settings", bundle: .module))
    }
}

/// One page as a grouped form.
struct SettingsPageView: View {
    /// The page to show.
    let page: SettingsPage

    /// The page's sections and rows.
    var body: some View {
        // A grouped form, like System Settings.
        Form {
            // Each section.
            ForEach(Array(page.sections.enumerated()), id: \.offset) { _, section in
                // With its heading, if any.
                Section {
                    // Its rows.
                    ForEach(section.rows) { row in
                        // Each row builds its own control.
                        row.content()
                    }
                } header: {
                    // The heading, if the section has one.
                    if let title = section.title {
                        // Plain text heading.
                        Text(title)
                    }
                }
            }
        }
        // Grouped style.
        .formStyle(.grouped)
        // The page title in the toolbar.
        .navigationTitle(page.title)
    }
}

/// Every row matching the search, grouped under its page.
struct SettingsSearchResultsView: View {
    /// The pages to search.
    let catalog: SettingsCatalog
    /// Holds the query; clicking a page heading jumps there.
    @Bindable var navigation: SettingsNavigation

    /// Results or an empty state.
    var body: some View {
        // Run the search.
        let results = catalog.search(navigation.query)
        // Nothing found: the standard search empty state.
        if results.isEmpty {
            // "No results for …".
            ContentUnavailableView.search(text: navigation.query)
        } else {
            // A grouped form of matching rows.
            Form {
                // One section per page.
                ForEach(results) { result in
                    // The rows themselves, live and editable.
                    Section {
                        // Each matching row.
                        ForEach(result.rows) { row in
                            // Each row builds its own control.
                            row.content()
                        }
                    } header: {
                        // The page name, clickable to jump there.
                        Button {
                            // Leave search mode.
                            navigation.query = ""
                            // Go to the page.
                            navigation.selectedPageID = result.page.id
                        } label: {
                            // Icon and page title.
                            Label(result.page.title, systemImage: result.page.systemImage)
                        }
                        // Looks like a heading, acts like a link.
                        .buttonStyle(.plain)
                    }
                }
            }
            // Grouped style.
            .formStyle(.grouped)
            // Toolbar title.
            .navigationTitle(Text("Search", bundle: .module))
        }
    }
}
