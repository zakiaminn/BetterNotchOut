import CoreGraphics
import Foundation
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
import Testing

@testable import Keystrokes

/// The keystroke display: naming keys, joining typing, and listening only while shown.
@MainActor
@Suite("Keystrokes")
struct KeystrokesTests {
    /// A US-like layout for a few keys.
    static func translate(_ keyCode: Int64, _ shift: Bool) -> String? {
        // A few letters and a digit.
        let keys: [Int64: (String, String)] = [
            0: ("a", "A"), 4: ("h", "H"), 34: ("i", "I"), 40: ("k", "K"), 18: ("1", "!"),
        ]
        // Looked up.
        return keys[keyCode].map { shift ? $0.1 : $0.0 }
    }

    /// Special keys, combinations, typing and modifiers alone.
    @Test func namesKeys() {
        // A shortcut.
        let save = KeyNames.stroke(
            for: KeyPress(keyCode: 40, flags: [.maskCommand, .maskShift]), translate: Self.translate)
        // Modifiers in menu order, then the key in capitals.
        #expect(save == Stroke(label: "⇧⌘K", kind: .key, isShortcut: true))
        // A special key with Shift is a key but not a shortcut.
        #expect(
            KeyNames.stroke(for: KeyPress(keyCode: 48, flags: .maskShift), translate: Self.translate)
                == Stroke(label: "⇧⇥", kind: .key, isShortcut: false))
        // Shift changes what's typed.
        #expect(KeyNames.stroke(for: KeyPress(keyCode: 18, flags: .maskShift), translate: Self.translate)?.label == "!")
        // A function key with Control.
        #expect(
            KeyNames.stroke(for: KeyPress(keyCode: 122, flags: .maskControl), translate: Self.translate)?.label == "⌃F1"
        )
        // A plain space joins the typing.
        #expect(KeyNames.stroke(for: KeyPress(keyCode: 49, flags: []), translate: Self.translate)?.kind == .text)
        // A modifier alone shows nothing.
        #expect(KeyNames.stroke(for: KeyPress(keyCode: 55, flags: .maskCommand), translate: Self.translate) == nil)
        // An unknown key shows nothing.
        #expect(KeyNames.stroke(for: KeyPress(keyCode: 200, flags: []), translate: Self.translate) == nil)
    }

    /// Typing joins into one cap; the same shortcut counts up; old caps drop off.
    @Test func joinsStrokes() {
        // A model.
        let model = KeystrokesModel()
        // A start time.
        let start = Date()
        // "hi".
        model.add(Stroke(label: "h", kind: .text, isShortcut: false), at: start)
        // Soon after.
        model.add(Stroke(label: "i", kind: .text, isShortcut: false), at: start.addingTimeInterval(0.2))
        // ⌘K twice.
        model.add(Stroke(label: "⌘K", kind: .key, isShortcut: true), at: start.addingTimeInterval(0.4))
        // Again.
        model.add(Stroke(label: "⌘K", kind: .key, isShortcut: true), at: start.addingTimeInterval(0.6))
        // Two caps.
        #expect(model.strokes.map(\.label) == ["hi", "⌘K"] && model.strokes.last?.count == 2)
        // After a long pause typing starts a new cap.
        model.add(Stroke(label: "a", kind: .text, isShortcut: false), at: start.addingTimeInterval(5))
        // Three caps.
        #expect(model.strokes.map(\.label) == ["hi", "⌘K", "a"])
        // Many keys.
        for index in 0..<10 {
            model.add(Stroke(label: "F\(index)", kind: .key, isShortcut: false), at: start.addingTimeInterval(6))
        }
        // Only the newest stay.
        #expect(model.strokes.count == KeystrokesModel.maxStrokes && model.strokes.last?.label == "F9")
    }

    /// Long typing keeps its end.
    @Test func trimsTyping() {
        // A model.
        let model = KeystrokesModel()
        // Now.
        let now = Date()
        // Thirty characters at once.
        for _ in 0..<30 { model.add(Stroke(label: "a", kind: .text, isShortcut: false), at: now) }
        // Capped, with a mark in front.
        #expect(
            model.strokes.first?.label.count == KeystrokesModel.maxText
                && model.strokes.first?.label.hasPrefix("…") == true)
    }

    /// Nothing listens while off; shortcuts-only hides typing; turning off clears everything.
    @Test func listensOnlyWhileShown() async throws {
        // A tap that never installs.
        let tap = EventTapCenter.detached()
        // Settings of their own.
        let settings = SettingsStore(defaults: MemoryDefaults())
        // Keys stay on screen until the test is over, however long the other tests keep the main thread busy.
        settings.set(60, for: KeystrokesSettings.hold)
        // The context.
        let context = FeatureContext(
            featureID: KeystrokesFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry())
        // The feature.
        let feature = KeystrokesFeature(
            context: context,
            environment: KeystrokesEnvironment(
                tapCenter: tap, translate: { Self.translate($0, $1) }, now: { Date() }, showsWindows: false))
        // Started.
        try await feature.start()
        // Off: no tap wanted.
        #expect(tap.wanted == nil)
        // On.
        feature.show()
        // A tap for key presses.
        #expect(tap.wanted?.mask.contains(.keyDown) == true && tap.wanted?.filters == false)
        // "a" typed.
        tap.deliver(TapEvent(type: .keyDown, keyCode: 0))
        // Shown.
        try await waitUntil { feature.model.strokes.map(\.label) == ["a"] }
        // Shortcuts only.
        settings.set(true, for: KeystrokesSettings.shortcutsOnly)
        // "h" typed.
        tap.deliver(TapEvent(type: .keyDown, keyCode: 4))
        // ⌘K.
        tap.deliver(TapEvent(type: .keyDown, keyCode: 40, flags: .maskCommand))
        // Only the shortcut was added.
        try await waitUntil { feature.model.strokes.map(\.label) == ["a", "⌘K"] }
        // Off.
        feature.hide()
        // No tap, no caps.
        #expect(tap.wanted == nil && feature.model.strokes.isEmpty)
        // Stopped.
        await feature.stop()
    }

    /// Waits up to a second for a condition.
    /// - Parameter condition: The condition.
    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        // A hundred tries.
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        // Met.
        #expect(condition())
    }
}
