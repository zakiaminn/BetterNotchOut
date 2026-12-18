// AppKit provides NSMenu and NSText.
import AppKit
// Swift Testing provides @Test and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// The menu that makes editing shortcuts work in text fields.
@MainActor
struct EditMenuTests {
    /// Each shortcut has its action, sent to whichever text field is being edited.
    @Test func hasTheEditingShortcuts() throws {
        // The menu.
        let menu = EditMenu.make()
        // The app menu comes first, then Edit.
        #expect(menu.items.count == 2)
        // Edit's items.
        let items = try #require(menu.items.last?.submenu?.items)
        // Key to action.
        let actions = Dictionary(uniqueKeysWithValues: items.map { ($0.keyEquivalent, $0.action) })
        // Select all.
        #expect(actions["a"] == #selector(NSText.selectAll(_:)))
        // Copy.
        #expect(actions["c"] == #selector(NSText.copy(_:)))
        // Paste.
        #expect(actions["v"] == #selector(NSText.paste(_:)))
        // Cut.
        #expect(actions["x"] == #selector(NSText.cut(_:)))
        // Undo and redo.
        #expect(actions["z"] == Selector(("undo:")) && actions["Z"] == Selector(("redo:")))
        // Nothing has a target of its own, and every key needs ⌘.
        #expect(items.allSatisfy { $0.target == nil && $0.keyEquivalentModifierMask == .command })
        // ⌘Q must not quit the island.
        #expect(actions["q"] == nil)
    }
}
