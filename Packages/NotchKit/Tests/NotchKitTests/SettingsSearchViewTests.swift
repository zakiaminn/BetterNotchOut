// AppKit provides windows that are never shown.
import AppKit
// The settings' store, in memory.
import NotchTestSupport
// SwiftUI provides the view types.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// The search's results in the real settings window, which is never shown.
@MainActor
@Suite("Settings search view")
struct SettingsSearchViewTests {
    /// Which rows' controls were built.
    @MainActor
    private final class Built {
        /// The IDs, with the page's.
        var places: Set<String> = []
    }

    /// Many pages, all of which the letter "s" finds.
    /// - Parameter built: Hears of every control that's built.
    private func makeCatalog(_ built: Built) -> SettingsCatalog {
        // An empty catalog.
        let catalog = SettingsCatalog()
        // Thirty pages.
        for page in 0..<30 {
            // With twenty rows each.
            let rows = (0..<20).map { row in
                // A row that tells when it's built.
                SettingsRow(id: "row\(row)", title: "Setting \(row)", section: "Section") {
                    // Counted, and drawn.
                    built.places.insert("page\(page)#row\(row)")
                    // A real control.
                    return Toggle("Setting \(row)", isOn: .constant(true))
                }
            }
            // The page.
            catalog.register(
                SettingsPage(id: "page\(page)", title: "Page \(page)", systemImage: "gear", order: page, rows: rows))
        }
        // Ready.
        return catalog
    }

    /// The settings window, away from every display.
    /// - Parameters:
    ///   - catalog: The pages.
    ///   - navigation: The page and the search.
    private func makeWindow(_ catalog: SettingsCatalog, _ navigation: SettingsNavigation) -> NSWindow {
        // As the app has it.
        let root = SettingsRootView(
            catalog: catalog, navigation: navigation, settings: SettingsStore(defaults: MemoryDefaults()))
        // Never put on screen.
        let window = NSWindow(contentViewController: NSHostingController(rootView: root))
        // Ours to release.
        window.isReleasedWhenClosed = false
        // As large as in the app.
        window.setContentSize(NSSize(width: 780, height: 540))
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

    /// All views of a kind below another one.
    /// - Parameters:
    ///   - kind: Which kind.
    ///   - view: Where to look.
    private func views<View: NSView>(_ kind: View.Type, in view: NSView?) -> [View] {
        // Itself, if it's one, and all below it.
        [view as? View].compactMap { $0 } + (view?.subviews ?? []).flatMap { views(kind, in: $0) }
    }

    /// How many lines the results have, by their height; nil while no results are on screen.
    /// - Parameter window: The window.
    private func lineCount(in window: NSWindow) -> Int? {
        // Only the results have the listener next to them.
        guard let listener = views(SearchFieldListener.self, in: window.contentView).first else { return nil }
        // Outwards from there.
        var around = listener.superview
        // Until what scrolls turns up.
        while let view = around {
            // All lines are equally high, with a margin above and below.
            if let content = views(NSScrollView.self, in: view).first?.documentView {
                // Also those that aren't drawn.
                return Int(((content.frame.height - 2 * SettingsHitList.margin) / SettingsHitRow.height).rounded())
            }
            // Further out.
            around = view.superview
        }
        // Not yet.
        return nil
    }

    /// A search shows its results without building the control of a single row.
    @Test func searchBuildsNoControls() async throws {
        // Nothing so far.
        let built = Built()
        // Six hundred rows.
        let catalog = makeCatalog(built)
        // On the first page.
        let navigation = SettingsNavigation(selectedPageID: "page0")
        // The window.
        let window = makeWindow(catalog, navigation)
        // Closed at the end.
        defer { window.close() }
        // The page comes up, with its controls: the counting works.
        #expect(try await draw(window) { !built.places.isEmpty })
        // From here on.
        built.places = []
        // One letter, two, and back to one: nearly everything fits.
        for query in ["s", "se", "s"] {
            // Typed.
            navigation.query = query
            // All rows, and no page: "page" has no "s".
            let hits = catalog.search(query)
            // Six hundred.
            #expect(hits.count == 600)
            // They're on screen.
            #expect(try await draw(window) { lineCount(in: window) == hits.count })
        }
        // Fewer.
        navigation.query = "setting 19"
        // One on each page, and all rows of page 19.
        let hits = catalog.search(navigation.query)
        // On screen.
        #expect(try await draw(window) { lineCount(in: window) == hits.count })
        // No control was built for any of it.
        #expect(built.places.isEmpty)
        // One of them is opened.
        navigation.go(to: "page7#row19")
        // Its page is built, and only that one.
        #expect(try await draw(window) { built.places.contains("page7#row19") })
        // Nothing else.
        #expect(built.places.allSatisfy { $0.hasPrefix("page7#") })
    }

    /// Without results there are no lines.
    @Test func nothingFoundHasNoLines() async throws {
        // Counts, though nobody looks.
        let catalog = makeCatalog(Built())
        // Searching.
        let navigation = SettingsNavigation(selectedPageID: "page0")
        // The window.
        let window = makeWindow(catalog, navigation)
        // Closed at the end.
        defer { window.close() }
        // Something.
        navigation.query = "s"
        // Six hundred lines.
        #expect(try await draw(window) { lineCount(in: window) == 600 })
        // Nothing.
        navigation.query = "sx"
        // They're gone.
        #expect(try await draw(window) { lineCount(in: window) == nil })
    }

    /// The setting a result leads to lights up on its page. macOS ignores some backgrounds in a form without a word.
    @Test func openedSettingLightsUp() throws {
        /// Draws a form with one setting.
        /// - Parameter isLit: Whether the light is on.
        /// - Returns: The picture's bytes.
        func picture(isLit: Bool) throws -> Data {
            // As on a page.
            let form = Form { Toggle("Setting", isOn: .constant(true)).modifier(SettingsRowLight(isLit: isLit)) }
                // The same style.
                .formStyle(.grouped)
            // Never put on screen.
            let window = NSWindow(contentViewController: NSHostingController(rootView: form))
            // Ours to release.
            window.isReleasedWhenClosed = false
            // Closed at the end.
            defer { window.close() }
            // Room for one row.
            window.setContentSize(NSSize(width: 300, height: 120))
            // What's in it.
            let view = try #require(window.contentView)
            // In its place.
            view.layoutSubtreeIfNeeded()
            // An empty picture.
            let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            // Drawn.
            view.cacheDisplay(in: view.bounds, to: picture)
            // Every pixel.
            return try #require(picture.tiffRepresentation)
        }
        // Without the light.
        let dark = try picture(isLit: false)
        // Two pictures of the same thing are the same, so a difference means something.
        #expect(try picture(isLit: false) == dark)
        // The light can be seen.
        #expect(try picture(isLit: true) != dark)
    }

    /// The arrow keys and Return reach the results while the keyboard is in the search field, and only there.
    @Test func keysReachTheResults() throws {
        // A window with two fields.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered,
            defer: false)
        // Ours to release.
        window.isReleasedWhenClosed = false
        // Closed at the end.
        defer { window.close() }
        // The search field.
        let search = NSSearchField(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
        // Any other one.
        let other = NSTextField(frame: NSRect(x: 0, y: 40, width: 100, height: 24))
        // Listens.
        let listener = SearchFieldListener()
        // Where the keys went.
        var steps: [Int] = []
        // Noted.
        listener.move = { steps.append($0) }
        // Return, as a step of its own.
        listener.open = { steps.append(0) }
        // In the window.
        for view in [search, other, listener] { window.contentView?.addSubview(view) }
        /// Presses a key in the window.
        /// - Parameters:
        ///   - key: Which one.
        ///   - flags: What's held.
        /// - Returns: Whether the listener kept it.
        func press(_ key: NSEvent.SpecialKey, _ flags: NSEvent.ModifierFlags = []) throws -> Bool {
            // As AppKit writes it.
            let characters = String(key.unicodeScalar)
            // As the keyboard sends it; arrow keys also say that they're function keys.
            let event = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags.union([.function, .numericPad]), timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 0))
            // Heard.
            return listener.take(event)
        }
        // In the search field.
        #expect(window.makeFirstResponder(search))
        // Down.
        #expect(try press(.downArrow))
        // Up.
        #expect(try press(.upArrow))
        // Return.
        #expect(try press(.carriageReturn))
        // The cursor's own keys stay with the field.
        #expect(try !press(.leftArrow))
        // Selecting text, too.
        #expect(try !press(.downArrow, .shift))
        // In another field.
        #expect(window.makeFirstResponder(other))
        // It isn't about the results.
        #expect(try !press(.downArrow))
        // Nor is Return.
        #expect(try !press(.carriageReturn))
        // Three keys did something.
        #expect(steps == [1, -1, 0])
    }
}
