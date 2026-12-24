// SwiftUI provides the view types.
import SwiftUI

/// The Settings window: a sidebar of pages with a search field, and the selected page (or the
/// search results) on the right (APP-01 shell).
struct SettingsRootView: View {
    /// The pages.
    let catalog: SettingsCatalog
    /// Selected page and search text.
    @Bindable var navigation: SettingsNavigation
    /// The settings, for "Restore Defaults".
    let settings: SettingsStore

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
                    SettingsPageView(page: page, navigation: navigation, settings: settings)
                        // Every page starts at its top.
                        .id(page.id)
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
    /// Knows the row to point at.
    @Bindable var navigation: SettingsNavigation
    /// The settings, for "Restore Defaults".
    let settings: SettingsStore
    /// The row that's lit up right now.
    @State private var litRowID: String?

    /// The page's sections and rows.
    var body: some View {
        // Scrolls to a row when asked.
        ScrollViewReader { scroller in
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
                                // Found by the scroller.
                                .id(row.id)
                                // Lit up for a moment after a jump.
                                .listRowBackground(litRowID == row.id ? Color.accentColor.opacity(0.18) : nil)
                        }
                    } header: {
                        // The heading, if the section has one.
                        if let title = section.title {
                            // Plain text heading.
                            Text(title)
                        }
                    }
                }
                // Back to how it was.
                if !page.settingPrefixes.isEmpty {
                    // At the end of every page that has something to restore.
                    Section { RestoreDefaultsRow(page: page, settings: settings) }
                }
            }
            // Grouped style.
            .formStyle(.grouped)
            // The page title in the toolbar.
            .navigationTitle(page.title)
            // Once per jump, also while the page is already open.
            .task(id: navigation.targetRowID) { await point(with: scroller) }
        }
    }

    /// Scrolls to the row somebody asked for and lights it up for a moment.
    /// - Parameter scroller: Scrolls the form.
    private func point(with scroller: ScrollViewProxy) async {
        // Nothing asked for, or not on this page.
        guard let target = navigation.targetRowID, page.rows.contains(where: { $0.id == target }) else { return }
        // The form needs a moment to lay out its rows.
        try? await Task.sleep(for: .milliseconds(120))
        // In the middle, so the rows around it show too.
        withAnimation(.easeOut(duration: 0.2)) {
            // There.
            scroller.scrollTo(target, anchor: .center)
            // Lit up.
            litRowID = target
        }
        // Long enough to notice.
        try? await Task.sleep(for: .seconds(1.6))
        // Like the others again.
        withAnimation(.easeOut(duration: 0.4)) { litRowID = nil }
        // The next jump to the same row counts again.
        if navigation.targetRowID == target { navigation.targetRowID = nil }
    }
}

/// Puts a page's settings back to their standard, after asking (APP-01).
struct RestoreDefaultsRow: View {
    /// The page.
    let page: SettingsPage
    /// The settings.
    let settings: SettingsStore
    /// Whether the user is asked.
    @State private var isAsking = false

    /// One button on the right.
    var body: some View {
        // Like the button in System Settings.
        HStack {
            // On the right.
            Spacer()
            // Asks first.
            Button {
                isAsking = true
            } label: {
                Text("Restore Defaults…", bundle: .module)
            }
            // Nothing was changed.
            .disabled(settings.restorable(page.settingPrefixes).isEmpty)
        }
        // What it does.
        .confirmationDialog(
            Text("Restore the standard settings of “\(page.title)”?", bundle: .module), isPresented: $isAsking
        ) {
            // Yes.
            Button(role: .destructive) {
                // This page only.
                settings.restoreDefaults(page.settingPrefixes)
            } label: {
                // What happens.
                Text("Restore Defaults", bundle: .module)
            }
        } message: {
            // What doesn't change.
            Text(
                """
                Things you added yourself, like links, cities or to-dos, stay. Whatever is turned on stays on.
                """, bundle: .module)
        }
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
                            // The control and a way to its page.
                            HStack(spacing: 10) {
                                // Each row builds its own control, sometimes of several parts.
                                VStack(alignment: .leading) { row.content() }
                                // To the row among its neighbors.
                                Button {
                                    // Leaves the search and lights the row up.
                                    navigation.go(to: "\(result.page.id)#\(row.id)")
                                } label: {
                                    // As in System Settings.
                                    Image(systemName: "chevron.forward")
                                        // Quiet.
                                        .foregroundStyle(.tertiary)
                                        // Easier to hit.
                                        .frame(width: 18, height: 22)
                                        // All of it.
                                        .contentShape(.rect)
                                }
                                // Just the symbol.
                                .buttonStyle(.plain)
                                // On hover.
                                .help(Text("Show in “\(result.page.title)”", bundle: .module))
                                // For VoiceOver.
                                .accessibilityLabel(
                                    Text("Show “\(row.title)” in “\(result.page.title)”", bundle: .module))
                            }
                        }
                    } header: {
                        // The page name, clickable to jump there.
                        Button {
                            // Leaves the search.
                            navigation.go(to: result.page.id)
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
