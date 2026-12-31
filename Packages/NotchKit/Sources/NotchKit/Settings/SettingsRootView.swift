// AppKit provides the window's title and clicks.
import AppKit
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

/// The list of pages, short enough to need no scrolling: the general ones, then the groups of features.
struct SettingsSidebar: View {
    /// The pages.
    let catalog: SettingsCatalog
    /// Knows the selected page.
    let navigation: SettingsNavigation

    /// What's marked: the page that shows, or the one that leads to it.
    private var marked: String? {
        // Up to the sidebar.
        navigation.selectedPageID.flatMap(catalog.sidebarPage(for:))?.id
    }

    /// One line per page, under its heading.
    var body: some View {
        // Read once.
        let marked = marked
        // One row per page.
        List(selection: Binding(get: { marked }, set: { select($0, instead: marked) })) {
            // Each heading.
            ForEach(Array(catalog.sidebar.enumerated()), id: \.offset) { _, group in
                // The first pages have none.
                if let heading = group.heading {
                    // Small, as macOS has it.
                    Section(heading) { rows(for: group.pages, marked: marked) }
                } else {
                    // At the top.
                    Section { rows(for: group.pages, marked: marked) }
                }
            }
        }
        // Wide enough for the longest name.
        .navigationSplitViewColumnWidth(min: 200, ideal: 218, max: 280)
    }

    /// The rows under one heading.
    /// - Parameters:
    ///   - pages: The pages.
    ///   - marked: The row that's marked.
    private func rows(for pages: [SettingsPage], marked: String?) -> some View {
        // Each page.
        ForEach(pages) { page in
            // Tile and title.
            Label {
                // Its name.
                Text(page.title)
            } icon: {
                // Its symbol on its color.
                SettingsTile(systemImage: page.systemImage, tint: page.tint, size: 20)
            }
            // As wide as the row, for the click below.
            .frame(maxWidth: .infinity, alignment: .leading)
            // On a page that this one leads to, a click on it goes back up. The list only tells of clicks on other rows.
            .background {
                // Only then.
                if page.id == marked, page.id != navigation.selectedPageID {
                    // Hears it.
                    ClickListener { navigation.go(to: page.id) }
                }
            }
            // Selection key.
            .tag(page.id)
        }
    }

    /// Shows another page of the sidebar.
    /// - Parameters:
    ///   - id: The page that was clicked, or that the arrow keys went to.
    ///   - marked: The one that's marked already.
    private func select(_ id: String?, instead marked: String?) {
        // The list also says so when nothing changed, or when it drew itself again.
        guard let id, id != marked else { return }
        // There, and out of the search.
        navigation.go(to: id)
    }
}

/// Hears clicks on the view it lies behind, without taking them away from anybody.
struct ClickListener: NSViewRepresentable {
    /// What a click does.
    let action: @MainActor () -> Void

    /// Makes the view that listens.
    func makeNSView(context: Context) -> ClickListenerView {
        // Draws nothing.
        ClickListenerView()
    }

    /// Hands over what a click does now.
    func updateNSView(_ view: ClickListenerView, context: Context) {
        // As it is now.
        view.action = action
    }
}

/// An empty view that listens as long as it's in a window.
final class ClickListenerView: NSView {
    /// What a click does.
    var action: @MainActor () -> Void = {}
    /// The listener, for this app's own clicks only.
    private var monitor: Any?

    /// Starts listening, or stops when the row goes away.
    override func viewDidMoveToWindow() {
        // As usual.
        super.viewDidMoveToWindow()
        // From another window, or for good.
        if let monitor { NSEvent.removeMonitor(monitor) }
        // Gone.
        monitor = nil
        // Not on screen.
        guard window != nil else { return }
        // Every click in the app, as soon as the button is down, like the list's own.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            // Looked at.
            self?.hear(event)
            // Passed on in any case.
            return event
        }
    }

    /// Runs the action if the click was on this view.
    /// - Parameter event: The click.
    func hear(_ event: NSEvent) {
        // In this window.
        guard event.window === window, window != nil else { return }
        // On this view.
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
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

    /// One of the two, below the way back.
    var body: some View {
        // Typing in the search field replaces the page with results.
        Group {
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
        // Always there, as in System Settings, so nothing jumps when there's somewhere to go.
        .toolbar {
            // Left of the title.
            ToolbarItem(placement: .navigation) { BackButton(catalog: catalog, navigation: navigation) }
        }
    }
}

/// The way back from a page, with the name of where it leads.
struct BackButton: View {
    /// The pages.
    let catalog: SettingsCatalog
    /// Knows where it leads.
    let navigation: SettingsNavigation

    /// An arrow and a name, or only a gray arrow when there's nowhere to go.
    var body: some View {
        // Results aren't a page; they end with the search field.
        let page = navigation.searchText == nil ? navigation.backPage(in: catalog) : nil
        // One click.
        Button {
            // Up, or to where the click came from.
            navigation.goBack(in: catalog)
        } label: {
            // Side by side.
            HStack(spacing: 5) {
                // Points where the text begins.
                Image(systemName: "chevron.backward").fontWeight(.semibold)
                // Where it leads.
                if let page { Text(page.title) }
            }
            // Room inside the button.
            .padding(.horizontal, page == nil ? 0 : 4)
        }
        // Nowhere to go.
        .disabled(page == nil)
        // As in System Settings and Safari.
        .keyboardShortcut("[", modifiers: .command)
        // Also without the name beside it.
        .help(Text("Back", bundle: .texts))
        // What VoiceOver says.
        .accessibilityLabel(page.map { Text("Back to \($0.title)", bundle: .texts) } ?? Text("Back", bundle: .texts))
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
    /// Whether "More options" is open. Closed again whenever the page is opened anew.
    @State private var showsMore = false

    /// The page's sections and rows.
    var body: some View {
        // Read once.
        let more = page.moreSections
        // Scrolls to a row when asked.
        ScrollViewReader { scroller in
            // A grouped form, like System Settings.
            Form {
                // Rows that change while the page is open.
                if let live = page.liveContent { live() }
                // What matters most.
                sections(page.firstSections)
                // The rest, on a long page.
                if !more.isEmpty {
                    // One row that opens and closes it.
                    Section { MoreOptionsRow(sections: more, isOpen: $showsMore) }
                    // Nothing of it is built while it's closed.
                    if showsMore { sections(more) }
                }
                // Back to how it was.
                if !page.settingPrefixes.isEmpty {
                    // At the end of every page that has something to restore.
                    Section { RestoreDefaultsRow(page: page, settings: settings) }
                }
            }
            // Grouped style.
            .formStyle(.grouped)
            // For rows that lead to other pages.
            .environment(navigation)
            // The page's name in the title bar.
            .navigationTitle(page.title)
            // Once per jump, also while the page is already open.
            .task(id: navigation.targetRowID) { await point(with: scroller) }
            // Back from a page that a row leads to.
            .task { await returnToRow(with: scroller) }
        }
    }

    /// Some of the page's sections, each with its rows.
    /// - Parameter sections: Which ones.
    private func sections(_ sections: [SettingsSection]) -> some View {
        // Each section.
        ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
            // With its heading, if any.
            Section {
                // Its rows.
                ForEach(section.rows) { row in
                    // Each row builds its own control.
                    row.content()
                        // Found by the scroller. The mark is behind the row, because in a form SwiftUI doesn't find the ID
                        // of a view whose type is erased.
                        .background { Color.clear.id(row.id) }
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
    }

    /// Scrolls as far as it takes to see the row of the page that Back just left.
    /// - Parameter scroller: Scrolls the form.
    private func returnToRow(with scroller: ScrollViewProxy) async {
        // Not after a click in the sidebar.
        guard let left = navigation.leftPageID else { return }
        // Once.
        navigation.leftPageID = nil
        // Its row may be among the rest.
        if page.isMore(left) { showsMore = true }
        // The form needs a moment to lay out its rows.
        try? await Task.sleep(for: .milliseconds(50))
        // The row has the page's ID.
        scroller.scrollTo(left)
    }

    /// Scrolls to the row somebody asked for and lights it up for a moment.
    /// - Parameter scroller: Scrolls the form.
    private func point(with scroller: ScrollViewProxy) async {
        // Nothing asked for, or not on this page.
        guard let target = navigation.targetRowID, page.rows.contains(where: { $0.id == target }) else { return }
        // It may be among the rest, which opens by itself then.
        if page.isMore(target) { showsMore = true }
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
