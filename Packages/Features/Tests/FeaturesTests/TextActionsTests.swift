// AppKit names the notification about apps in front.
import AppKit
// Foundation provides UserDefaults.
import Foundation
// NotchKit provides the context and tap center.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// SystemBridge provides the selection double.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import TextActions

/// Text actions: noticing selections, placing the bar and what the buttons do. No other app is
/// ever asked anything.
@MainActor
@Suite("Text actions")
struct TextActionsTests {
    /// A press and a release.
    /// - Parameters:
    ///   - start: Where it goes down.
    ///   - end: Where it comes up.
    private nonisolated static func drag(_ start: CGPoint, _ end: CGPoint) -> [TapEvent] {
        // Two events.
        [TapEvent(type: .leftMouseDown, location: start), TapEvent(type: .leftMouseUp, location: end)]
    }

    /// Drags and double clicks wake the main actor; plain clicks and modified drags don't.
    @Test func watcher() {
        // A watcher.
        let watcher = SelectionWatcher()
        // Two places.
        let (here, there) = (CGPoint(x: 10, y: 10), CGPoint(x: 80, y: 10))
        // One click.
        #expect(Self.drag(here, here).map { watcher.record($0, at: 1) } == [false, false])
        // Another, too late to be a double click.
        #expect(Self.drag(here, here).map { watcher.record($0, at: 3) } == [false, false])
        // A third, soon after.
        #expect(Self.drag(here, here).map { watcher.record($0, at: 3.3) } == [false, true])
        // Collected once.
        #expect(watcher.drain() == [.selected(here)] && watcher.drain().isEmpty)
        // A drag.
        #expect(Self.drag(here, there).map { watcher.record($0, at: 9) } == [false, true])
        // Where it ended.
        #expect(watcher.drain() == [.selected(there)])
        // Moving a window with ⌃⌥ held.
        _ = watcher.record(TapEvent(type: .leftMouseDown, location: here), at: 12)
        // Let go.
        #expect(
            !watcher.record(
                TapEvent(type: .leftMouseUp, flags: [.maskControl, .maskAlternate], location: there), at: 13))
        // While the bar is shown, every press matters.
        watcher.setShown(true)
        // Pressed.
        #expect(watcher.record(TapEvent(type: .leftMouseDown, location: there), at: 14))
        // Told.
        #expect(watcher.drain() == [.pressed(there)])
    }

    /// The bar goes over the text, under it at the top of the screen, and never off the sides.
    @Test func placement() {
        // A screen under a menu bar.
        let screen = CGRect(x: 0, y: 30, width: 1000, height: 770)
        // The bar.
        let size = CGSize(width: 200, height: 40)
        // A shorthand.
        let place = { (selection: CGRect?, pointer: CGPoint) in
            BarPlacement.frame(for: size, selection: selection, pointer: pointer, in: screen)
        }
        // Over a word in the middle.
        #expect(place(CGRect(x: 450, y: 400, width: 100, height: 20), .zero).origin == CGPoint(x: 400, y: 352))
        // Under one at the top.
        #expect(place(CGRect(x: 450, y: 50, width: 100, height: 20), .zero).minY == 78)
        // Inside the left edge.
        #expect(place(CGRect(x: 0, y: 400, width: 30, height: 20), .zero).minX == 8)
        // A whole paragraph: at the pointer.
        #expect(place(CGRect(x: 100, y: 400, width: 800, height: 200), CGPoint(x: 700, y: 590)).midX == 700)
        // No frame: over the pointer.
        #expect(place(nil, CGPoint(x: 500, y: 500)).maxY < 500)
        // Letting go far away didn't select it.
        #expect(!BarPlacement.isPlausible(.zero, for: CGRect(x: 400, y: 400, width: 50, height: 20)))
        // Unknown is believed.
        #expect(BarPlacement.isPlausible(.zero, for: nil))
    }

    /// Dictionaries know words, engines know sentences.
    @Test func suitability() {
        // A word and a page.
        let page = String(repeating: "word ", count: 200)
        // For a word, everything.
        #expect(TextAction.lookUp.suits("serendipity") && TextAction.search.suits("serendipity"))
        // For a page, less.
        #expect(!TextAction.lookUp.suits(page) && !TextAction.search.suits(page) && TextAction.copy.suits(page))
    }

    /// A bar without a panel.
    private final class TestBar: TextBarPresenting {
        /// Where it is.
        var frame: CGRect?
        /// How often it was shown.
        var shows = 0

        /// Shows the bar.
        /// - Parameters:
        ///   - model: What's on it.
        ///   - selection: Where the text is.
        ///   - pointer: The pointer.
        func show(_ model: TextActionsModel, for selection: CGRect?, pointer: CGPoint) {
            // Over the text.
            frame = CGRect(x: 300, y: 300, width: 200, height: 40)
            // Counted.
            shows += 1
        }

        /// Takes it away.
        func hide() { frame = nil }
    }

    /// Everything a test needs.
    @MainActor
    private final class Setup {
        /// The bar.
        let bar = TestBar()
        /// What's selected.
        let selection = MemorySelection(
            SelectedText(text: " hello world\n", frame: CGRect(x: 350, y: 350, width: 100, height: 20)))
        /// The tap.
        let tap = EventTapCenter.detached()
        /// Tells about other apps; the real one would close the bar whenever somebody uses the Mac meanwhile.
        let workspace = NotificationCenter()
        /// Opened pages.
        var opened: [URL] = []
        /// Copied text.
        var copied: [String] = []
        /// Seconds since a key or scroll.
        var quiet: TimeInterval = 1000
        /// Whether the pointer is on one of our windows.
        var isOurs = false

        /// Waits until something is true.
        func eventually(_ condition: () -> Bool) async -> Bool {
            // Counted in looks, so a busy Mac gets more time.
            for _ in 0..<1000 {
                // It is.
                if condition() { return true }
                // Everybody else first.
                try? await Task.sleep(for: .milliseconds(10))
            }
            // It never was.
            return false
        }

        /// The permissions.
        let permissions = TestPermissions(granted: [.accessibility])
        /// Popups.
        let popups = PopupRecorder()

        /// A started feature.
        /// - Parameter lifetime: How long the bar stays.
        func start(lifetime: Duration = .seconds(60)) async throws -> (TextActionsFeature, FeatureContext) {
            // Settings of its own.
            let context = FeatureContext(
                featureID: TextActionsFeature.id,
                settings: SettingsStore(defaults: MemoryDefaults()),
                permissions: await permissions.center(knowing: [.accessibility]), tabs: TabRegistry(),
                activities: popups.center())
            // The feature.
            let feature = TextActionsFeature(
                context: context,
                environment: TextActionsEnvironment(
                    selection: selection, tapCenter: tap, bar: bar,
                    frontApp: { OtherApp(processID: 42, name: "Notes", bundleID: "com.example.notes", path: nil) },
                    isOurs: { [unowned self] _ in isOurs }, pointer: { .zero }, quiet: { [unowned self] in quiet },
                    open: { [unowned self] in opened.append($0) }, copy: { [unowned self] in copied.append($0) },
                    settleDelay: .zero, lifetime: lifetime, workspace: workspace))
            // Started.
            try await feature.start()
            // Ready.
            return (feature, context)
        }

        /// Drags near the text and waits for the answer.
        /// - Parameters:
        ///   - feature: The feature.
        ///   - end: Where the mouse is let go.
        func drag(_ feature: TextActionsFeature, to end: CGPoint = CGPoint(x: 440, y: 360)) async {
            // Over the text.
            for event in TextActionsTests.drag(CGPoint(x: 350, y: 360), end) { tap.deliver(event) }
            // Collected.
            feature.collectNews()
            // Handled.
            await feature.work?.value
        }
    }

    /// Selecting shows the bar with tidy text; the buttons do their work and close it.
    @Test func showsAndActs() async throws {
        // Everything.
        let setup = Setup()
        // Started.
        let (feature, context) = try await setup.start()
        // Only presses and releases are watched.
        #expect(
            setup.tap.wanted?.mask == TapEventMask([.leftMouseDown, .leftMouseUp]) && setup.tap.wanted?.filters == false
        )
        // Selected.
        await setup.drag(feature)
        // Shown, without the stray spaces.
        #expect(setup.bar.frame != nil && feature.model.text == "hello world")
        // The app in front was asked.
        #expect(await setup.selection.asked == [42])
        // Copied.
        feature.perform(.copy)
        // Closed and forgotten.
        #expect(setup.copied == ["hello world"] && setup.bar.frame == nil && feature.model.text.isEmpty)
        // Again.
        await setup.drag(feature)
        // Searched, every word.
        feature.perform(.search)
        // Again.
        await setup.drag(feature)
        // Looked up.
        feature.perform(.lookUp)
        // Both opened.
        #expect(
            setup.opened.map(\.absoluteString) == ["https://duckduckgo.com/?q=hello%20world", "dict://hello%20world"])
        // Again.
        await setup.drag(feature)
        // Translated in the bar.
        feature.perform(.translate)
        // Still there.
        #expect(setup.bar.frame != nil && feature.model.translating?.request.text == "hello world")
        // Finished.
        if let request = feature.model.translating?.request { feature.model.translating = .done(request, "bonjour") }
        // Clicked.
        feature.model.copyTranslation()
        // Copied and closed.
        #expect(setup.copied.last == "bonjour" && setup.bar.frame == nil)
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(context.resources.isEmpty && setup.tap.wanted == nil)
    }

    /// The bar stays away from our windows, ignored apps, far-off drags and empty selections.
    @Test func staysAway() async throws {
        // Everything.
        let setup = Setup()
        // Started.
        let (feature, context) = try await setup.start()
        // In the island.
        setup.isOurs = true
        // Dragged.
        await setup.drag(feature)
        // Elsewhere again.
        setup.isOurs = false
        // Far from the text: a title bar.
        await setup.drag(feature, to: CGPoint(x: 900, y: 20))
        // An app the user doesn't want it in.
        context.settings[TextActionsSettings.ignoredApps] = ["com.example.notes"]
        // Dragged.
        await setup.drag(feature)
        // Wanted again.
        context.settings[TextActionsSettings.ignoredApps] = []
        // Nothing selected.
        await setup.selection.select(SelectedText(text: "  ", frame: nil))
        // Dragged.
        await setup.drag(feature)
        // Never shown.
        #expect(setup.bar.shows == 0)
        // Permission taken away.
        setup.permissions.set(.accessibility, granted: false)
        // Noticed.
        await context.permissions.refresh()
        // Nothing is watched.
        #expect(setup.tap.wanted == nil)
        // Stopped.
        await feature.stop()
    }

    /// Clicking elsewhere, typing or going to another app closes the bar.
    @Test func closes() async throws {
        // Everything.
        let setup = Setup()
        // Started; it wouldn't close by itself for a minute.
        let (feature, _) = try await setup.start()
        // Shown.
        await setup.drag(feature)
        // Pressed on the bar itself.
        setup.tap.deliver(TapEvent(type: .leftMouseDown, location: CGPoint(x: 310, y: 310)))
        // Collected.
        feature.collectNews()
        // Handled.
        await feature.work?.value
        // Still there.
        #expect(setup.bar.frame != nil)
        // Pressed elsewhere.
        setup.tap.deliver(TapEvent(type: .leftMouseDown, location: .zero))
        // Collected.
        feature.collectNews()
        // Handled.
        await feature.work?.value
        // Gone.
        #expect(setup.bar.frame == nil)
        // Let go, then shown again.
        setup.tap.deliver(TapEvent(type: .leftMouseUp, location: .zero))
        // Selected.
        await setup.drag(feature)
        // Shown.
        #expect(setup.bar.frame != nil)
        // Another app comes to the front.
        setup.workspace.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        // Gone.
        #expect(await setup.eventually { setup.bar.frame == nil })
        // Again.
        await setup.drag(feature)
        // Shown.
        #expect(setup.bar.frame != nil)
        // Somebody types.
        setup.quiet = 0
        // Noticed.
        await feature.fading?.value
        // Gone.
        #expect(setup.bar.frame == nil)
        // Stopped.
        await feature.stop()
    }

    /// Left alone, the bar goes away by itself.
    @Test func fades() async throws {
        // Everything.
        let setup = Setup()
        // Started, with a short life.
        let (feature, _) = try await setup.start(lifetime: .milliseconds(1))
        // Shown.
        await setup.drag(feature)
        // Once; on a busy Mac it may be gone already.
        #expect(setup.bar.shows == 1)
        // Left alone.
        await feature.fading?.value
        // Gone.
        #expect(setup.bar.frame == nil)
        // Stopped.
        await feature.stop()
    }
}
