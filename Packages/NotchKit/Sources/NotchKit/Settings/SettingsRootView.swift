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
        // The standard two-column layout. Each side is a view of its own, so a typed letter only redraws the results.
        NavigationSplitView {
            // The pages.
            SettingsSidebar(catalog: catalog, navigation: navigation)
        } detail: {
            // The page, or what the search found.
            SettingsDetailView(catalog: catalog, navigation: navigation, settings: settings)
        }
        // The search field at the top of the sidebar.
        .searchable(text: $navigation.query, placement: .sidebar, prompt: Text("Search settings", bundle: .texts))
        // Once the window is up, so the first letter doesn't have to wait for it.
        .task { catalog.prepareSearch() }
    }
}

/// The list of pages.
struct SettingsSidebar: View {
    /// The pages.
    let catalog: SettingsCatalog
    /// Knows the selected page.
    @Bindable var navigation: SettingsNavigation

    /// One line per page.
    var body: some View {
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
    }
}

/// The selected page, or the results while somebody searches.
struct SettingsDetailView: View {
    /// The pages.
    let catalog: SettingsCatalog
    /// Selected page and search text.
    let navigation: SettingsNavigation
    /// The settings, for "Restore Defaults".
    let settings: SettingsStore

    /// One of the two.
    var body: some View {
        // Typing in the search field replaces the page with results.
        if let text = navigation.searchText {
            // What was found on all pages.
            SettingsSearchResultsView(text: text, catalog: catalog, navigation: navigation)
        } else if let page = navigation.selectedPageID.flatMap(catalog.page(id:)) {
            // The selected page's form.
            SettingsPageView(page: page, navigation: navigation, settings: settings)
                // Every page starts at its top.
                .id(page.id)
        } else {
            // Nothing selected (only if there are no pages at all).
            Text("Choose a page", bundle: .texts)
                // Dimmed.
                .foregroundStyle(.secondary)
        }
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
                                .modifier(SettingsRowLight(isLit: litRowID == row.id))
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

/// Lights a setting up, in the color of the chosen search result.
///
/// Its own shape, because macOS ignores `listRowBackground` in a grouped form.
struct SettingsRowLight: ViewModifier {
    /// Whether it's lit right now.
    let isLit: Bool

    /// The row, with the light behind it.
    func body(content: Content) -> some View {
        // The row's size stays the same.
        content.background {
            // Only for a moment.
            if isLit {
                // Rounded a little less than the box around it.
                RoundedRectangle(cornerRadius: 8)
                    // See-through.
                    .fill(Color.accentColor.opacity(0.18))
                    // Nearly to the edges of the row.
                    .padding(-8)
            }
        }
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
                Text("Restore Defaults…", bundle: .texts)
            }
            // Nothing was changed.
            .disabled(
                settings.restorable(page.settingPrefixes).isEmpty
                    && !HeaderButtonChoices.canBringBack(on: page, in: settings))
        }
        // What it does.
        .confirmationDialog(
            Text("Restore the standard settings of “\(page.title)”?", bundle: .texts), isPresented: $isAsking
        ) {
            // Yes.
            Button(role: .destructive) {
                // This page only, and without taking the buttons of what stays on off the island.
                HeaderButtonChoices.restoreDefaults(of: page, in: settings)
            } label: {
                // What happens.
                Text("Restore Defaults", bundle: .texts)
            }
        } message: {
            // What doesn't change.
            Text(
                """
                Things you added yourself, like links, cities or to-dos, stay. Whatever is turned on stays on.
                """, bundle: .texts)
        }
    }
}
