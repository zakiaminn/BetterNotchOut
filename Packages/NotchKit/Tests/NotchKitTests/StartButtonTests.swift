// AppKit provides a window that's never shown.
import AppKit
// NotchUI provides the motion the island's services carry.
import NotchUI
// SwiftUI provides the settings page.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// A feature that shows nothing until somebody clicks its button.
@MainActor
private final class WaitingTestFeature: Feature {
    /// Stable key.
    static let id: FeatureID = "test.waiting"
    /// Anywhere.
    static let group: FeatureGroup = .code
    /// Display name.
    static let displayName = "Waiting"
    /// Started with its button.
    static let startButton: StartButton? = .onOff("test.waiting.toggle")
    /// The switch and what comes with it.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Only that.
        SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "hourglass",
            order: FeatureSettingsPages.order, rows: [context.enabledRow()])
    }
    /// The context the registry gave us.
    private let context: FeatureContext
    /// Whether it does something, where the page can follow it.
    private let state = WaitingState()

    /// Stores the context.
    init(context: FeatureContext) {
        // Keep it.
        self.context = context
    }

    /// Adds its button.
    func start() async throws {
        // On and off with each click.
        context.addHeaderButton(
            IslandHeaderButton(
                id: "test.waiting.toggle", title: "Wait", systemImage: "hourglass",
                isActive: { [state] _ in state.isOn }, action: { [state] _ in state.isOn.toggle() }))
    }

    /// Takes the button away.
    func stop() async {
        // The ledger knows it.
        context.resources.releaseAll()
    }
}

/// Whether the feature above does something.
@MainActor
@Observable
private final class WaitingState {
    /// On or off.
    var isOn = false
}

/// A feature turned on has to show how it's started: with its button on the island and on its page (CORE-08).
@MainActor
@Suite("Start buttons")
struct StartButtonTests {
    /// The feature's button.
    private let start = "test.waiting.toggle"
    /// Private settings.
    private let settings: SettingsStore
    /// The feature's switch.
    private let registry: FeatureRegistry
    /// The island, which has the buttons.
    private let island: IslandServices

    /// One feature that's off, and an island with its three buttons.
    init() throws {
        // In memory only.
        settings = SettingsStore(defaults: try makeTestDefaults())
        // Started.
        (registry, island) = Self.launch(with: settings)
    }

    /// The app as it is after a launch.
    /// - Parameter settings: What's stored.
    private static func launch(with settings: SettingsStore) -> (FeatureRegistry, IslandServices) {
        // Shared by the feature and the island.
        let (tabs, buttons) = (TabRegistry(), HeaderButtonRegistry())
        // The features.
        let registry = FeatureRegistry(
            featureTypes: [WaitingTestFeature.self], settings: settings, permissions: PermissionsCenter(), tabs: tabs,
            buttons: buttons)
        // The island.
        let island = IslandServices(
            settings: settings, motion: MotionSystem(readSystemReduceMotion: { false }), tabs: tabs, buttons: buttons,
            status: StatusRegistry(), actions: IslandActions(openSettings: { _ in }))
        // Both.
        return (registry, island)
    }

    /// The buttons on the island.
    private var shown: [String] { island.visibleHeaderButtons.map(\.id) }

    /// Turns the feature off and on again.
    /// - Parameter registry: Its switch.
    private func turnOffAndOn(_ registry: FeatureRegistry) async {
        // Off.
        await registry.setEnabled(false, for: WaitingTestFeature.self)
        // On.
        await registry.setEnabled(true, for: WaitingTestFeature.self)
    }

    /// The feature's own page.
    private func makePage() throws -> SettingsPage {
        // As the app builds it.
        try #require(
            FeatureSettingsPages.pages(
                registry: registry, settings: settings, permissions: PermissionsCenter(), island: island
            ).first)
    }

    /// Settings → Tabs, as far as "Restore Defaults" goes.
    private func makeTabsPage() -> SettingsPage {
        // The same settings as the real one.
        var page = SettingsPage(
            id: CorePageID.tabs, title: "Tabs", systemImage: "gear", order: 0, rows: [],
            settingPrefixes: ["tabs.", "header."])
        // Its buttons.
        page.startButtons = [start]
        // Ready.
        return page
    }

    /// Turning a feature on puts its button on the island, after the ones that are there.
    @Test func turningOnShowsTheButton() async {
        // Only the standard ones.
        #expect(shown == [HeaderButtonID.pin, HeaderButtonID.settings])
        // On.
        await registry.setEnabled(true, for: WaitingTestFeature.self)
        // It's there.
        #expect(shown == [HeaderButtonID.pin, HeaderButtonID.settings, start])
        // The Features page and the tour say so.
        #expect(registry.waitsForItsButton(WaitingTestFeature.self))
        // Off.
        await registry.setEnabled(false, for: WaitingTestFeature.self)
        // Gone.
        #expect(shown == [HeaderButtonID.pin, HeaderButtonID.settings])
        // With nothing to say.
        #expect(!registry.waitsForItsButton(WaitingTestFeature.self))
        // On again.
        await registry.setEnabled(true, for: WaitingTestFeature.self)
        // Once, where it was.
        #expect(shown == [HeaderButtonID.pin, HeaderButtonID.settings, start])
    }

    /// A button that was hidden by hand stays hidden, whatever happens to its feature, until it's shown by hand.
    @Test func hiddenByHandStaysHidden() async {
        // On, with its button.
        await registry.setEnabled(true, for: WaitingTestFeature.self)
        // Hidden in Settings.
        HeaderButtonChoices.current(in: settings).setShown(start, false)
        // Gone.
        #expect(!shown.contains(start))
        // Off and on.
        await turnOffAndOn(registry)
        // Still gone.
        #expect(!shown.contains(start))
        // Nothing says that it's there.
        #expect(!registry.waitsForItsButton(WaitingTestFeature.self))
        // The app quits.
        await registry.stopAll()
        // It's opened again.
        let (registry, island) = Self.launch(with: settings)
        // Its features start.
        await registry.start()
        // The feature runs.
        #expect(registry.status(of: WaitingTestFeature.id) == .running)
        // Without its button.
        #expect(!island.visibleHeaderButtons.map(\.id).contains(start))
        // Off and on after that.
        await turnOffAndOn(registry)
        // Still.
        #expect(!island.visibleHeaderButtons.map(\.id).contains(start))
        // Shown by hand.
        HeaderButtonChoices.current(in: settings).setShown(start, true)
        // It's there.
        #expect(island.visibleHeaderButtons.map(\.id).last == start)
        // As if nothing had happened.
        #expect(settings[TabSettings.hiddenHeaderButtons].isEmpty)
    }

    /// An update changes nothing about features that were on before: no button turns up by itself.
    @Test func whatWasOnBeforeStaysAsItWas() async {
        // As version 0.1.2 left it: on.
        settings[FeatureRegistry.enabledKey(for: WaitingTestFeature.self)] = true
        // With a list of the user's own.
        settings[TabSettings.headerButtons] = [HeaderButtonID.settings, HeaderButtonID.hide]
        // The new version starts.
        await registry.start()
        // It runs.
        #expect(registry.status(of: WaitingTestFeature.id) == .running)
        // The island is the same.
        #expect(shown == [HeaderButtonID.settings, HeaderButtonID.hide])
        // Also when something turns on what's on already.
        await registry.setEnabled(true, for: WaitingTestFeature.self)
        // Nothing new.
        #expect(shown == [HeaderButtonID.settings, HeaderButtonID.hide])
        // Nothing was noted.
        #expect(settings[TabSettings.hiddenHeaderButtons].isEmpty)
    }

    /// The minimal layout has a list of its own, which only changes while the layout is in use.
    @Test func minimalLayoutHasItsOwnList() async {
        // On in the usual layout.
        await registry.setEnabled(true, for: WaitingTestFeature.self)
        // The other one.
        settings[AppearanceSettings.minimalEnabled] = true
        // It stays as short as it was.
        #expect(shown == [HeaderButtonID.settings])
        // Turned on while it's in use.
        await turnOffAndOn(registry)
        // Otherwise nothing would be seen of it.
        #expect(shown == [HeaderButtonID.settings, start])
        // Hidden there.
        HeaderButtonChoices.current(in: settings).setShown(start, false)
        // Once more.
        await turnOffAndOn(registry)
        // It stays hidden there.
        #expect(shown == [HeaderButtonID.settings])
        // Back to the usual layout.
        settings[AppearanceSettings.minimalEnabled] = false
        // It's still shown here.
        #expect(shown == [HeaderButtonID.pin, HeaderButtonID.settings, start])
    }

    /// The arrows in the list move a button past its neighbor, also when buttons of features that are off are between
    /// them, and those keep their place.
    @Test func orderSkipsWhatIsOff() async {
        // On.
        await registry.setEnabled(true, for: WaitingTestFeature.self)
        // Another feature's button, which is off, sits in between.
        settings[TabSettings.headerButtons] = [HeaderButtonID.pin, "off", start]
        // Moved up.
        HeaderButtonChoices.standard(in: settings).swap(start, HeaderButtonID.pin)
        // Past what's visible.
        #expect(shown == [start, HeaderButtonID.pin])
        // The other one is where it was.
        #expect(settings[TabSettings.headerButtons] == [start, "off", HeaderButtonID.pin])
    }

    /// "Restore Defaults" on the Tabs page puts the list back, but whatever is turned on stays on with its button.
    @Test func restoringTheTabsPage() async {
        // The page.
        let page = makeTabsPage()
        // Nothing to bring back.
        #expect(!HeaderButtonChoices.canBringBack(on: page, in: settings))
        // Restored all the same.
        HeaderButtonChoices.restoreDefaults(of: page, in: settings)
        // The button of a feature that nobody turned on stays away.
        #expect(settings[TabSettings.headerButtons] == TabSettings.headerButtons.defaultValue)
        // On.
        await registry.setEnabled(true, for: WaitingTestFeature.self)
        // A list of the user's own.
        settings[TabSettings.headerButtons] = [start, HeaderButtonID.hide]
        // Restored.
        HeaderButtonChoices.restoreDefaults(of: page, in: settings)
        // The standard ones, and the feature's.
        #expect(shown == [HeaderButtonID.pin, HeaderButtonID.settings, start])
        // Hidden by hand.
        HeaderButtonChoices.standard(in: settings).setShown(start, false)
        // That can be restored.
        #expect(HeaderButtonChoices.canBringBack(on: page, in: settings))
        // Restored.
        HeaderButtonChoices.restoreDefaults(of: page, in: settings)
        // It's back.
        #expect(shown == [HeaderButtonID.pin, HeaderButtonID.settings, start])
        // The hiding is forgotten.
        #expect(!HeaderButtonChoices.canBringBack(on: page, in: settings))
        // The minimal layout's list is on another page.
        settings[AppearanceSettings.minimalEnabled] = true
        // Hidden there.
        HeaderButtonChoices.current(in: settings).setShown(start, false)
        // Nothing to do with this page.
        #expect(!HeaderButtonChoices.canBringBack(on: page, in: settings))
        // Restored all the same.
        HeaderButtonChoices.restoreDefaults(of: page, in: settings)
        // Untouched.
        #expect(shown == [HeaderButtonID.settings])
    }

    /// "Restore Defaults" on the feature's page brings its button back, and leaves the other buttons alone.
    @Test func restoringTheFeaturesPage() async throws {
        // On.
        await registry.setEnabled(true, for: WaitingTestFeature.self)
        // A list of the user's own.
        settings[TabSettings.headerButtons] = [start, HeaderButtonID.hide]
        // The page.
        let page = try makePage()
        // It knows the button.
        #expect(page.startButtons == [start])
        // Nothing to bring back.
        #expect(!HeaderButtonChoices.canBringBack(on: page, in: settings))
        // Hidden by hand.
        HeaderButtonChoices.current(in: settings).setShown(start, false)
        // That can be restored.
        #expect(HeaderButtonChoices.canBringBack(on: page, in: settings))
        // Restored.
        HeaderButtonChoices.restoreDefaults(of: page, in: settings)
        // The user's other button is still the first.
        #expect(shown == [HeaderButtonID.hide, start])
        // The feature is still on.
        #expect(registry.isEnabled(WaitingTestFeature.self))
    }

    /// The hidden buttons are part of a backup and reach the other Macs, like the list itself.
    @Test func hiddenButtonsAreBackedUp() {
        // Each list, and what was hidden from it.
        for key in [
            TabSettings.headerButtons, TabSettings.hiddenHeaderButtons, AppearanceSettings.minimalButtons,
            AppearanceSettings.minimalHiddenButtons,
        ] {
            // Both.
            #expect(AppTraces.isCopied(key.name) && AppTraces.isSynced(key.name), "\(key.name)")
        }
    }

    /// The feature's page has a button that does the same as the one on the island, also while that one is hidden.
    @Test func pageStartsTheFeature() async {
        // The lines on the page.
        let rows = StartButtonRows(
            start: .onOff(start), type: WaitingTestFeature.self, registry: registry, island: island)
        // The feature is off.
        rows.click()
        // Nothing happens.
        #expect(!rows.isActive)
        // On.
        await registry.setEnabled(true, for: WaitingTestFeature.self)
        // Its button is hidden on the island.
        HeaderButtonChoices.current(in: settings).setShown(start, false)
        // It isn't doing anything yet.
        #expect(!rows.isActive)
        // Started from the page.
        rows.click()
        // It does.
        #expect(rows.isActive)
        // And ended.
        rows.click()
        // Nothing again.
        #expect(!rows.isActive)
    }

    /// The feature's page has a switch for its button once the feature is on, and that switch does what it says.
    @Test func pageShowsAndHidesTheButton() async throws {
        // The page.
        let page = try makePage()
        // In a window that's never put on screen.
        let window = NSWindow(
            contentViewController: NSHostingController(
                rootView: SettingsPageView(
                    page: page, navigation: SettingsNavigation(selectedPageID: page.id), settings: settings)))
        // Ours to release.
        window.isReleasedWhenClosed = false
        // Closed at the end.
        defer { window.close() }
        // As large as in the app.
        window.setContentSize(NSSize(width: 560, height: 400))
        // Off: only the feature's switch.
        #expect(try await draw(window) { switches(in: window).count == 1 })
        // On.
        await registry.setEnabled(true, for: WaitingTestFeature.self)
        // Its button's switch is below, and it's on as well.
        #expect(try await draw(window) { switches(in: window).map(\.state) == [.on, .on] })
        // Off.
        switches(in: window).last?.performClick(nil)
        // The button is gone, and stays away.
        #expect(!shown.contains(start))
        // By hand.
        #expect(HeaderButtonChoices.current(in: settings).isHiddenByHand(start))
        // The feature is still on.
        #expect(registry.isEnabled(WaitingTestFeature.self))
        // The page knows.
        #expect(try await draw(window) { switches(in: window).map(\.state) == [.on, .off] })
        // On again.
        switches(in: window).last?.performClick(nil)
        // It's back.
        #expect(shown.last == start)
    }

    /// The switches in a window, from top to bottom.
    /// - Parameter window: Where to look.
    private func switches(in window: NSWindow) -> [NSSwitch] {
        // Windows count from the bottom.
        views(NSSwitch.self, in: window.contentView).sorted {
            // The higher one first.
            $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY
        }
    }

    /// All views of a kind below another one.
    /// - Parameters:
    ///   - kind: Which kind.
    ///   - view: Where to look.
    private func views<View: NSView>(_ kind: View.Type, in view: NSView?) -> [View] {
        // Itself, if it's one, and all below it.
        [view as? View].compactMap { $0 } + (view?.subviews ?? []).flatMap { views(kind, in: $0) }
    }

    /// Lets the window draw itself until something is there. It counts looks, not seconds: a busy Mac only takes longer.
    /// - Parameters:
    ///   - window: The window.
    ///   - condition: What should become true.
    /// - Returns: Whether it did.
    private func draw(_ window: NSWindow, until condition: () -> Bool) async throws -> Bool {
        // Far more often than it takes.
        for _ in 0..<500 {
            // Now.
            window.contentView?.layoutSubtreeIfNeeded()
            // There.
            if condition() { return true }
            // What SwiftUI does later.
            try await Task.sleep(for: .milliseconds(10))
        }
        // Never.
        return false
    }
}
