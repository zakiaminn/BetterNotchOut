// AppKit provides windows that are never shown.
import AppKit
// The settings' store, in memory.
import NotchTestSupport
// SwiftUI provides the rows.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// Remembers which rows were built.
@MainActor
private final class BuiltRows {
    /// Their IDs.
    var ids: Set<String> = []

    /// Builds a row, and remembers it.
    /// - Parameter id: Its ID.
    func row(_ id: String) -> some View {
        // Built.
        ids.insert(id)
        // Something to see.
        return Text(verbatim: "Row \(id)")
    }
}

/// Tests for "More options" at the end of a long page.
@MainActor
@Suite("More options", .serialized)
struct MoreOptionsTests {
    /// A page with two settings that show, and three that wait.
    /// - Parameter built: Remembers what's built.
    private func makePage(_ built: BuiltRows) -> SettingsPage {
        // Under two headings, each with both kinds.
        SettingsPage(
            id: "long", title: "Long", systemImage: "x", order: 0,
            rows: [
                // Shows.
                SettingsRow(id: "size", title: "Size", section: "Shape") { built.row("size") },
                // Waits.
                SettingsRow(id: "height", title: "Height", section: "Shape", isMore: true) { built.row("height") },
                // Shows.
                SettingsRow(id: "color", title: "Color", section: "Fill") { built.row("color") },
                // Waits.
                SettingsRow(id: "angle", title: "Angle", section: "Fill", isMore: true) { built.row("angle") },
                // Waits, and its heading was there before.
                SettingsRow(id: "corner", title: "Corner", section: "Shape", isMore: true) { built.row("corner") },
            ])
    }

    /// A window with that page and a short one.
    /// - Parameters:
    ///   - navigation: Knows the page.
    ///   - built: Remembers what's built.
    private func makeWindow(_ navigation: SettingsNavigation, _ built: BuiltRows) -> NSWindow {
        // Two pages.
        let catalog = SettingsCatalog()
        // The long one.
        catalog.register(makePage(built))
        // The short one.
        catalog.register(
            SettingsPage(
                id: "short", title: "Short", systemImage: "x", order: 1,
                rows: [SettingsRow(id: "only", title: "Only") { built.row("only") }]))
        // As the settings window has them.
        let root = SettingsDetailView(
            catalog: catalog, navigation: navigation, settings: SettingsStore(defaults: MemoryDefaults()))
        // Never put on screen.
        let window = NSWindow(contentViewController: NSHostingController(rootView: root))
        // Ours to release.
        window.isReleasedWhenClosed = false
        // Room for all of it.
        window.setContentSize(NSSize(width: 600, height: 700))
        // Ready.
        return window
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

    /// Every row is in one of the two parts, and each heading is there once in each.
    @Test func rowsAreInOnePart() {
        // The page.
        let page = makePage(BuiltRows())
        // What shows.
        #expect(page.firstSections.map(\.title) == ["Shape", "Fill"])
        // Its rows.
        #expect(page.firstSections.map { $0.rows.map(\.id) } == [["size"], ["color"]])
        // What waits. "Shape" isn't there twice, though "Fill" is between its rows.
        #expect(page.moreSections.map(\.title) == ["Shape", "Fill"])
        // Its rows.
        #expect(page.moreSections.map { $0.rows.map(\.id) } == [["height", "corner"], ["angle"]])
        // One that waits.
        #expect(page.isMore("angle"))
        // One that shows, one that isn't there, and none.
        #expect(!page.isMore("size") && !page.isMore("nothing") && !page.isMore(nil))
    }

    /// While "More options" is closed, nothing in it is built. A link to one of its rows opens it, from another page
    /// and also when the page is there already.
    @Test func linksOpenIt() async throws {
        // Nothing yet.
        let built = BuiltRows()
        // On the long page.
        let navigation = SettingsNavigation(selectedPageID: "long")
        // The window.
        let window = makeWindow(navigation, built)
        // Closed at the end.
        defer { window.close() }
        // What matters is there.
        #expect(try await draw(window) { built.ids.isSuperset(of: ["size", "color"]) })
        // Nothing else follows.
        for _ in 0..<20 { _ = try await draw(window) { true } }
        // The rest wasn't built.
        #expect(built.ids == ["size", "color"])
        // A link to a row that shows.
        navigation.go(to: "long#color")
        // It's found and lights up, and that ends.
        #expect(try await draw(window) { navigation.targetRowID == nil })
        // Still closed.
        #expect(built.ids == ["size", "color"])
        // A link to one that waits, on the same page.
        navigation.go(to: "long#angle")
        // It's there.
        #expect(try await draw(window) { built.ids.contains("angle") })
        // The other page.
        navigation.go(to: "short")
        // There.
        #expect(try await draw(window) { built.ids.contains("only") })
        // From the beginning.
        built.ids = []
        // Back to the page itself.
        navigation.go(to: "long")
        // There.
        #expect(try await draw(window) { built.ids.isSuperset(of: ["size", "color"]) })
        // Closed again.
        #expect(built.ids == ["size", "color"])
        // Away.
        navigation.go(to: "short")
        // There.
        #expect(try await draw(window) { built.ids.contains("only") })
        // From the beginning.
        built.ids = []
        // Straight to a row that waits.
        navigation.go(to: "long#corner")
        // There, with the others.
        #expect(
            try await draw(window) { built.ids.isSuperset(of: ["size", "color", "height", "angle", "corner"]) })
    }

    /// VoiceOver finds a button that says whether it's open, and pressing it opens and closes it.
    @Test func voiceOverOpensIt() async throws {
        // SwiftUI only says what's in a view while somebody asks; VoiceOver sets this too, here it's for this test.
        let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        // On.
        _ = NSApplication.shared.perform(setValue, with: true as NSNumber, with: "AXEnhancedUserInterface")
        // And off again.
        defer { _ = NSApplication.shared.perform(setValue, with: false as NSNumber, with: "AXEnhancedUserInterface") }
        // Nothing yet.
        let built = BuiltRows()
        // The window.
        let window = makeWindow(SettingsNavigation(selectedPageID: "long"), built)
        // Closed at the end.
        defer { window.close() }
        /// The row as VoiceOver sees it: its name begins with "More options".
        func more() -> NSObject? { AccessibleElement.find(in: window.contentView) { $0.hasPrefix("More options") } }
        /// What it says about itself.
        func value() -> String? { more().flatMap { AccessibleElement.answer($0, "accessibilityValue") as? String } }
        // There, and closed.
        #expect(try await draw(window) { value() == "Collapsed" })
        // A button.
        #expect(more().flatMap { AccessibleElement.answer($0, "accessibilityRole") as? String } == "AXButton")
        // What it says.
        let label = try #require(more().flatMap { AccessibleElement.answer($0, "accessibilityLabel") as? String })
        // With the headings, so it's clear what's in it. How they're joined depends on the region.
        #expect(label.contains("Shape") && label.contains("Fill"), "\(label)")
        // Pressed.
        #expect(AccessibleElement.press(try #require(more())))
        // Open.
        #expect(try await draw(window) { value() == "Expanded" && built.ids.contains("height") })
        // Pressed again.
        #expect(AccessibleElement.press(try #require(more())))
        // Closed.
        #expect(try await draw(window) { value() == "Collapsed" })
    }

    /// With keyboard navigation switched on in System Settings, Tab gets to it and Space opens and closes it.
    @Test func keyboardOpensIt() async throws {
        // Only for this process, and only while the test runs; nothing is saved.
        let domain = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        // As if keyboard navigation were on.
        UserDefaults.standard.setVolatileDomain(
            domain.merging(["AppleKeyboardUIMode": 2]) { $1 }, forName: UserDefaults.argumentDomain)
        // As it was.
        defer { UserDefaults.standard.setVolatileDomain(domain, forName: UserDefaults.argumentDomain) }
        // Nothing yet.
        let built = BuiltRows()
        // The window.
        let window = makeWindow(SettingsNavigation(selectedPageID: "long"), built)
        // Closed at the end.
        defer { window.close() }
        /// Presses a key in this window. No other program gets it.
        /// - Parameters:
        ///   - key: The character.
        ///   - code: The key's number.
        func press(_ key: String, _ code: UInt16) throws {
            // Down and up.
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                // The event.
                let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                    isARepeat: false, keyCode: code)
                // Straight to the window.
                window.sendEvent(try #require(event))
            }
        }
        // What matters is there.
        #expect(try await draw(window) { built.ids.isSuperset(of: ["size", "color"]) })
        // From the beginning of the page.
        window.makeFirstResponder(window.contentView)
        // The page has only one thing to get to.
        try press("\t", 48)
        // SwiftUI moves the focus a moment later.
        for _ in 0..<20 {
            _ = try await draw(window) { true }
            try await Task.sleep(for: .milliseconds(10))
        }
        // Open.
        try press(" ", 49)
        // Its rows are there.
        #expect(try await draw(window) { built.ids.contains("height") })
    }

    /// A hint on the island is a button that leads to its setting, and only words where nobody can open Settings.
    @Test func hintsLeadToSettings() async throws {
        // SwiftUI only says what's in a view while somebody asks.
        let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        // On.
        _ = NSApplication.shared.perform(setValue, with: true as NSNumber, with: "AXEnhancedUserInterface")
        // And off again.
        defer { _ = NSApplication.shared.perform(setValue, with: false as NSNumber, with: "AXEnhancedUserInterface") }
        // Where clicks led.
        var places: [String?] = []
        // Two hints, one of them about something else.
        let hints = VStack {
            // Leads somewhere.
            Text(verbatim: "Add cities").opensSettings(at: "feature.worldclock#cities")
            // Doesn't.
            Text(verbatim: "Offline").opensSettings(at: nil)
        }
        // As on the island, and as in a picture.
        for canOpen in [true, false] {
            // What a click does.
            var open: (@MainActor (String?) -> Void)?
            // On the island.
            if canOpen { open = { places.append($0) } }
            // Never put on screen.
            let window = NSWindow(
                contentViewController: NSHostingController(rootView: hints.environment(\.openSettingsPlace, open)))
            // Ours to release.
            window.isReleasedWhenClosed = false
            // Closed at the end.
            defer { window.close() }
            /// What a hint is.
            /// - Parameter label: Its words.
            func role(_ label: String) -> String? {
                // As VoiceOver sees it; plain words have them as their value.
                AccessibleElement.find(in: window.contentView) { $0 == label }
                    .flatMap { AccessibleElement.answer($0, "accessibilityRole") as? String }
            }
            // Drawn.
            #expect(try await draw(window) { role("Offline") != nil })
            // Only words.
            #expect(role("Offline") == "AXStaticText")
            // A button, if it can lead somewhere.
            #expect(role("Add cities") == (canOpen ? "AXButton" : "AXStaticText"))
            // Pressed.
            if canOpen, let hint = AccessibleElement.find(in: window.contentView, where: { $0 == "Add cities" }) {
                // It reacts.
                #expect(AccessibleElement.press(hint))
            }
        }
        // There.
        #expect(places == ["feature.worldclock#cities"])
    }
}

/// Looks at a view the way VoiceOver does. SwiftUI's own elements only answer by name.
@MainActor
private enum AccessibleElement {
    /// What an element says about itself.
    /// - Parameters:
    ///   - element: The element.
    ///   - key: The question.
    static func answer(_ element: Any, _ key: String) -> Any? {
        // Only elements that know the question.
        guard let element = element as? NSObject, element.responds(to: NSSelectorFromString(key)) else { return nil }
        // The answer.
        return element.value(forKey: key)
    }

    /// The first element with a name, or with words, that fit.
    /// - Parameters:
    ///   - root: Where to look.
    ///   - fits: Whether they do.
    static func find(in root: Any?, where fits: (String) -> Bool) -> NSObject? {
        // Nowhere to look.
        guard let root else { return nil }
        // Its name and its words.
        for key in ["accessibilityLabel", "accessibilityValue"] {
            // This one.
            if let text = answer(root, key) as? String, fits(text) { return root as? NSObject }
        }
        // What's in it.
        for child in answer(root, "accessibilityChildren") as? [Any] ?? [] {
            // The first one.
            if let found = find(in: child, where: fits) { return found }
        }
        // Not here.
        return nil
    }

    /// Presses an element, as VoiceOver does.
    /// - Parameter element: The element.
    /// - Returns: Whether it reacted.
    static func press(_ element: NSObject) -> Bool {
        // What VoiceOver calls.
        let selector = NSSelectorFromString("accessibilityPerformPress")
        // It can't be pressed.
        guard element.responds(to: selector) else { return false }
        /// What the method looks like.
        typealias Press = @convention(c) (NSObject, Selector) -> ObjCBool
        // Called by its name, because the element's type isn't public.
        return unsafeBitCast(element.method(for: selector), to: Press.self)(element, selector).boolValue
    }
}
