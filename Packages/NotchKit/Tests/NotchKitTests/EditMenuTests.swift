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

    /// A text field's editor answers every action, and Select All really selects.
    @Test func textFieldsAnswerTheShortcuts() throws {
        // What edits the text in a text field.
        let editor = NSTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 20))
        // Some text.
        editor.string = "keep awake"
        // Edit's items.
        let items = try #require(EditMenu.make().items.last?.submenu?.items)
        // Undo and redo go to the window instead.
        for item in items where !["z", "Z"].contains(item.keyEquivalent) {
            // It knows the action.
            #expect(editor.responds(to: item.action))
        }
        // ⌘A.
        let selectAll = try #require(items.first { $0.keyEquivalent == "a" })
        // Nothing is selected yet.
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        // As the menu sends it.
        #expect(NSApplication.shared.sendAction(try #require(selectAll.action), to: editor, from: selectAll))
        // All of it.
        #expect(editor.selectedRange() == NSRange(location: 0, length: 10))
    }
}
