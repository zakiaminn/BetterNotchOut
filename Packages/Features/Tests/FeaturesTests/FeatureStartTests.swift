// Foundation makes the empty home folder.
import Foundation
// Settings that leave no files behind.
import NotchTestSupport
// NotchUI provides the motion the island's services carry.
import NotchUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The umbrella, which knows every feature.
@testable import Features
// The buttons and the settings pages.
@testable import NotchKit

/// Nobody turns a feature on and sees nothing: each one that waits for a click on its button puts that button on the
/// island and has it on its page, also a feature that's added later (CORE-08).
@MainActor
@Suite("Starting features", .serialized)
struct FeatureStartTests {
    /// Makes the empty home folder that features get outside the app; everyone's Mac has one.
    init() throws {
        // Temporary, never the real one.
        try FileManager.default.createDirectory(at: UserHome.directory, withIntermediateDirectories: true)
    }

    /// A feature with a button either has a tab, which shows that it's there, or names the button it's started with.
    @Test func featuresWithAButtonSayHowTheyStart() async throws {
        // Those that name one, for the count at the end.
        var waiting: Set<FeatureID> = []
        // Every feature.
        for type in BuiltInFeatures.all() {
            // What it brings along.
            let (tabs, buttons) = (TabRegistry(), HeaderButtonRegistry())
            // Fresh services for each.
            let context = FeatureContext(
                featureID: type.id, settings: SettingsStore(defaults: MemoryDefaults()),
                permissions: PermissionsCenter(), tabs: tabs, buttons: buttons)
            // Make the feature.
            let feature = type.init(context: context)
            // Start it.
            try await feature.start()
            // Its buttons.
            let ids = buttons.buttons.map(\.id)
            // The one it's started with.
            if let start = type.startButton {
                // It's really there, or nothing would show up.
                #expect(ids.contains(start.id), "\(type.id)")
                // Counted.
                waiting.insert(type.id)
            } else {
                // No button, or a tab beside it.
                #expect(ids.isEmpty || !tabs.tabs.isEmpty, "\(type.id) needs a startButton")
            }
            // Stop it.
            await feature.stop()
        }
        // The ones that did nothing visible in version 0.1.2.
        #expect(
            waiting == [
                "cursorEffects", "extraBrightness", "keepAwake", "keyboardCleaner", "keystrokes", "lidAwake",
                "lockButton", "lowPower", "micMute",
            ])
    }

    /// Turning one of them on puts its button on the island, and its page has the button too.
    @Test func turningOnShowsWhereItStarts() async throws {
        // Everything is allowed, without asking macOS.
        let permissions = await TestPermissions(granted: [.accessibility, .inputMonitoring]).center(
            knowing: [.accessibility, .inputMonitoring])
        // Those that are started with a button.
        for type in BuiltInFeatures.all() {
            // The others are done.
            guard let start = type.startButton else { continue }
            // Throwaway settings.
            let settings = SettingsStore(defaults: MemoryDefaults())
            // Off, also when it's on by default.
            settings[FeatureRegistry.enabledKey(for: type)] = false
            // Shared by the feature and the island.
            let (tabs, buttons) = (TabRegistry(), HeaderButtonRegistry())
            // Only this feature.
            let registry = FeatureRegistry(
                featureTypes: [type], settings: settings, permissions: permissions, tabs: tabs, buttons: buttons)
            // The island.
            let island = IslandServices(
                settings: settings, motion: MotionSystem(), tabs: tabs, buttons: buttons, status: StatusRegistry(),
                actions: IslandActions(openSettings: { _ in }))
            // Turned on in Settings or in the tour, which do the same.
            await registry.setEnabled(true, for: type)
            // It's on the island, after the ones that are always there.
            #expect(
                island.visibleHeaderButtons.map(\.id) == [HeaderButtonID.pin, HeaderButtonID.settings, start.id],
                "\(type.id)")
            // The pages in Settings.
            let pages = FeatureSettingsPages.pages(
                registry: registry, settings: settings, permissions: permissions, island: island)
            // Without one there'd be no way to start it from Settings.
            let page = try #require(pages.first, "\(type.id)")
            // With the button.
            #expect(page.startButtons == [start.id], "\(type.id)")
            // Its first row has the switch, and below that how it's started.
            let row = try #require(page.rows.first, "\(type.id)")
            // Found by that word, too.
            #expect(row.id == "enabled" && row.keywords.contains("start"), "\(type.id)")
            // Off again.
            await registry.setEnabled(false, for: type)
            // Nothing is left on the island.
            #expect(
                island.visibleHeaderButtons.map(\.id) == [HeaderButtonID.pin, HeaderButtonID.settings], "\(type.id)")
        }
    }
}
