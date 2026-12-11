// Foundation provides URL and UserDefaults.
import Foundation
// NotchKit provides the context and registries.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The features under test.
@testable import QuickActions

/// Records what would have been opened, so tests never open a link, an app or a shortcut.
@MainActor
final class RecordingLauncher: QuickLaunching {
    /// Everything asked for, in order.
    private(set) var opened: [QuickLaunch] = []
    /// How many times a failure was signalled.
    private(set) var failures = 0
    /// What `open` answers.
    var succeeds = true

    /// Records the request.
    /// - Parameter launch: What would have been opened.
    func open(_ launch: QuickLaunch) -> Bool {
        // Record it.
        opened.append(launch)
        // The canned answer.
        return succeeds
    }

    /// Counts the failure instead of beeping.
    func signalFailure() {
        // One more.
        failures += 1
    }
}

/// Quick actions and saved links: what each kind opens, saving, reordering and opening through
/// the launcher (HOME-07).
@MainActor
@Suite("Quick actions and saved links")
struct QuickActionsTests {
    /// A throwaway settings store.
    func makeSettings() -> SettingsStore {
        // A unique suite name.
        let suiteName = "QuickActionsTests.\(UUID().uuidString)"
        // Suites with a fresh name always exist; fall back to standard only to avoid a force unwrap.
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        // Start empty.
        defaults.removePersistentDomain(forName: suiteName)
        // Wrap it.
        return SettingsStore(defaults: defaults)
    }

    /// Links get https:// when typed without a scheme; only web addresses with a host pass.
    @Test func webAddresses() {
        // A bare host.
        #expect(QuickLinks.webURL(" example.com/docs ")?.absoluteString == "https://example.com/docs")
        // An explicit http address stays as it is.
        #expect(QuickLinks.webURL("http://localhost:8080")?.absoluteString == "http://localhost:8080")
        // A host and port without a scheme is still a link.
        #expect(QuickLinks.webURL("localhost:8080/app")?.absoluteString == "https://localhost:8080/app")
        // Other schemes aren't links.
        #expect(QuickLinks.webURL("ftp://example.com") == nil)
        // Not even without slashes.
        #expect(QuickLinks.webURL("mailto:someone@example.com") == nil)
        // A user name before the host is refused.
        #expect(QuickLinks.webURL("https://bank.example@evil.example") == nil)
        // Nor are files.
        #expect(QuickLinks.webURL("file:///etc/hosts") == nil)
        // Spaces inside aren't addresses.
        #expect(QuickLinks.webURL("not a link") == nil)
        // Nothing typed.
        #expect(QuickLinks.webURL("") == nil)
        // The host drops "www." for labels.
        #expect(QuickLinks.displayHost(URL(string: "https://www.github.com/x")!) == "github.com")
    }

    /// Each kind of action opens the right thing.
    @Test func actionKindsResolve() {
        // A link.
        #expect(
            QuickAction(title: "Docs", kind: .link, target: "example.com").launch
                == .url(URL(string: "https://example.com")!))
        // An app URL keeps its scheme.
        #expect(
            QuickAction(title: "Notes", kind: .appURL, target: "obsidian://open?vault=Notes").launch
                == .url(URL(string: "obsidian://open?vault=Notes")!))
        // File URLs are refused.
        #expect(QuickAction(title: "Hosts", kind: .appURL, target: "file:///etc/hosts").launch == nil)
        // An app by bundle ID.
        #expect(
            QuickAction(title: "Notes", kind: .app, target: " com.apple.Notes ").launch
                == .application(bundleID: "com.apple.Notes"))
        // A bundle ID can't contain spaces.
        #expect(QuickAction(title: "Bad", kind: .app, target: "com apple notes").launch == nil)
        // A shortcut goes through the Shortcuts app's URL, with its name escaped.
        #expect(
            QuickAction(title: "Scene", kind: .shortcut, target: "Lights & Music = 100%").launch
                == .url(URL(string: "shortcuts://run-shortcut?name=Lights%20%26%20Music%20%3D%20100%25")!))
        // An empty shortcut name opens nothing.
        #expect(QuickAction(title: "Empty", kind: .shortcut, target: "  ").launch == nil)
        // A new action takes its kind's symbol.
        #expect(QuickAction(title: "x", kind: .shortcut, target: "x").systemImage == "square.2.layers.3d")
        // An empty label shows the target.
        #expect(QuickAction(title: " ", kind: .app, target: "com.apple.Notes").displayTitle == "com.apple.Notes")
    }

    /// Lists save as JSON, keep their order, reorder, and survive damaged text.
    @Test func listsRoundTrip() {
        // Two actions.
        let first = QuickAction(title: "One", kind: .link, target: "one.example")
        // The second.
        let second = QuickAction(title: "Two", systemImage: "star", kind: .shortcut, target: "Two")
        // Saved and read back.
        #expect(JSONList.decode(QuickAction.self, from: JSONList.encode([first, second])) == [first, second])
        // Moving the second up swaps them.
        #expect([first, second].shifting(second.id, by: -1) == [second, first])
        // Moving the first up stays put.
        #expect([first, second].shifting(first.id, by: -1) == [first, second])
        // A saved link round-trips too.
        let link = SavedLink(title: "", address: "www.example.com/a")
        // Saved and read back.
        #expect(JSONList.decode(SavedLink.self, from: JSONList.encode([link])) == [link])
        // Without a title, the host is the label.
        #expect(link.displayTitle == "example.com")
        // Damaged text reads as an empty list.
        #expect(JSONList.decode(SavedLink.self, from: "[{").isEmpty)
        // An empty list saves as nothing.
        #expect(JSONList.encode([SavedLink]()).isEmpty)
    }

    /// Clicking an action opens it through the launcher; one that can't open signals a failure.
    @Test func quickActionsOpenThroughLauncher() async throws {
        // The recorder.
        let launcher = RecordingLauncher()
        // The card registry.
        let cards = HomeCardRegistry()
        // The context.
        let context = FeatureContext(
            featureID: QuickActionsFeature.id, settings: makeSettings(), permissions: PermissionsCenter(),
            tabs: TabRegistry(), homeCards: cards)
        // The feature under test.
        let feature = QuickActionsFeature(context: context, launcher: launcher)
        // Start it.
        try await feature.start()
        // The card is offered.
        #expect(cards.cards.map(\.id) == [QuickActionsFeature.cardID])
        // Nothing opened by starting.
        #expect(launcher.opened.isEmpty)
        // Click a shortcut action.
        feature.open(QuickAction(title: "Scene", kind: .shortcut, target: "Movie Night"))
        // Its Shortcuts URL was opened.
        #expect(launcher.opened == [.url(URL(string: "shortcuts://run-shortcut?name=Movie%20Night")!)])
        // Click one that can't resolve.
        feature.open(QuickAction(title: "Bad", kind: .app, target: "not a bundle id"))
        // Nothing more was opened, and the user was told.
        #expect(launcher.opened.count == 1 && launcher.failures == 1)
        // The launcher refuses the next one.
        launcher.succeeds = false
        // Click an app.
        feature.open(QuickAction(title: "Notes", kind: .app, target: "com.apple.Notes"))
        // Asked, refused, and the user was told.
        #expect(launcher.opened.last == .application(bundleID: "com.apple.Notes") && launcher.failures == 2)
        // Stop it.
        await feature.stop()
        // The card is gone and nothing is left.
        #expect(cards.cards.isEmpty && context.resources.isEmpty)
    }

    /// Clicking a saved link opens its web address; a non-web address signals a failure.
    @Test func savedLinksOpenThroughLauncher() async throws {
        // The recorder.
        let launcher = RecordingLauncher()
        // The card registry.
        let cards = HomeCardRegistry()
        // The context.
        let context = FeatureContext(
            featureID: SavedLinksFeature.id, settings: makeSettings(), permissions: PermissionsCenter(),
            tabs: TabRegistry(), homeCards: cards)
        // The feature under test.
        let feature = SavedLinksFeature(context: context, launcher: launcher)
        // Start it.
        try await feature.start()
        // The card is offered.
        #expect(cards.cards.map(\.id) == [SavedLinksFeature.cardID])
        // Click a link.
        feature.open(SavedLink(title: "Docs", address: "developer.apple.com"))
        // Opened over https.
        #expect(launcher.opened == [.url(URL(string: "https://developer.apple.com")!)])
        // Click something that isn't a web address.
        feature.open(SavedLink(title: "Mail", address: "mailto:someone@example.com"))
        // Not opened; the user was told.
        #expect(launcher.opened.count == 1 && launcher.failures == 1)
        // Stop it.
        await feature.stop()
        // The card is gone and nothing is left.
        #expect(cards.cards.isEmpty && context.resources.isEmpty)
    }
}
