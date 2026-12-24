// Foundation provides UserDefaults.
import Foundation
// NotchKit provides the context.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// SystemBridge provides the names and typing doubles.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import Emoji

/// The emoji picker: order, search, tones, recents and typing. Nothing is typed for real.
@MainActor
@Suite("Emoji")
struct EmojiTests {
    /// A few emoji of each kind.
    private static let names: [String: [String]] = [
        "😂": ["face with tears of joy"], "🍕": ["pizza"], "👍": ["thumbs up sign"], "❤️": ["red heart"],
        "🇨🇦": ["flag of Canada"], "🐈": ["cat"], "😺": ["smiling cat face with open mouth"], "🤝": ["handshake"],
    ]

    /// Faces first and flags last; whole words beat starts of words; nicknames work.
    @Test func ordersAndSearches() async {
        // The list.
        let list = EmojiList(Self.names)
        // Faces, hearts, hands, animals, food, flags.
        #expect(list.entries.map(\.emoji) == ["😂", "😺", "❤️", "👍", "🤝", "🐈", "🍕", "🇨🇦"])
        // The cat itself before the face.
        #expect(await list.search("Cat").map(\.emoji) == ["🐈", "😺"])
        // By nickname.
        #expect(await list.search("lol").first?.emoji == "😂")
        // Every word must match, in any order.
        #expect(await list.search("mouth smil").map(\.emoji) == ["😺"])
        // Nothing.
        #expect(await list.search("zebra").isEmpty)
        // Everything.
        #expect(await list.search(" ").count == Self.names.count)
    }

    /// A tone goes after the one person in an emoji, and nowhere else.
    @Test func skinTones() {
        // A hand.
        #expect(EmojiTone.medium.applied(to: "👍") == "👍🏽")
        // A person with a job keeps the job.
        #expect(EmojiTone.dark.applied(to: "👩‍🔧") == "👩🏿‍🔧")
        // The color mark makes room.
        #expect(EmojiTone.light.applied(to: "☝️") == "☝🏻")
        // No skin, or several people.
        #expect(EmojiTone.dark.applied(to: "🍕") == "🍕" && EmojiTone.dark.applied(to: "👨‍👩‍👧") == "👨‍👩‍👧")
        // As it was.
        #expect(EmojiTone.standard.applied(to: "👍") == "👍")
    }

    /// Starts a picker with the tab open.
    /// - Parameters:
    ///   - keys: The typing double.
    ///   - popups: Records popups.
    ///   - copied: Gets copied text.
    private func open(
        keys: MemoryKeyTyper, popups: PopupRecorder, copied: @escaping @MainActor (String) -> Void = { _ in }
    ) async throws -> (EmojiFeature, FeatureContext) {
        // Settings of its own.
        let context = FeatureContext(
            featureID: EmojiFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry(), activities: popups.center())
        // The feature.
        let feature = EmojiFeature(
            context: context,
            environment: EmojiEnvironment(
                names: MemoryEmojiNames(Self.names), keys: keys, copy: copied, delay: .zero))
        // Started.
        try await feature.start()
        // Opened.
        await show(feature)
        // Ready.
        return (feature, context)
    }

    /// Opens the tab and waits for the grid.
    /// - Parameter feature: The picker.
    private func show(_ feature: EmojiFeature) async {
        // On screen.
        feature.visibilityChanged(true)
        // Loaded.
        await feature.loading?.value
        // Shown.
        await feature.searching?.value
    }

    /// Picking types it in the chosen tone, and it's first next time.
    @Test func typesAndRemembers() async throws {
        // Doubles.
        let keys = MemoryKeyTyper()
        // Open.
        let (feature, context) = try await open(keys: keys, popups: PopupRecorder())
        // Everything.
        #expect(feature.model.entries.count == Self.names.count && feature.model.recentCount == 0)
        // A tone.
        context.settings[EmojiSettings.tone] = .medium
        // The settings' observer runs on the main actor.
        await Task.yield()
        // Searched.
        feature.model.query = "thumbs"
        // Answered.
        await feature.searching?.value
        // Picked.
        feature.model.tone = .medium
        // The one found.
        feature.pick(try #require(feature.model.selected))
        // Typed.
        await feature.typing?.value
        // In the tone.
        #expect(keys.typed == ["👍🏽"])
        // Closed: nothing stays in memory.
        feature.visibilityChanged(false)
        // Empty.
        #expect(feature.model.entries.isEmpty && feature.model.query.isEmpty)
        // Again.
        await show(feature)
        // First, once, and without the tone it was typed in.
        #expect(feature.model.entries.first?.emoji == "👍" && feature.model.recentCount == 1)
        // None lost, none twice.
        #expect(Set(feature.model.entries.map(\.emoji)).count == Self.names.count)
        // The grid's ends hold.
        feature.model.move(by: -1)
        // Still the first.
        #expect(feature.model.selection == 0)
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(context.resources.isEmpty)
    }

    /// Without Accessibility it's copied, and the user is told.
    @Test func copiesWithoutPermission() async throws {
        // Not allowed.
        let keys = MemoryKeyTyper(allowed: false)
        // Popups.
        let popups = PopupRecorder()
        // Copied text.
        var copied: [String] = []
        // Open.
        let (feature, _) = try await open(keys: keys, popups: popups) { copied.append($0) }
        // The first.
        feature.pick(try #require(feature.model.selected))
        // Copied, not typed.
        #expect(copied == ["😂"] && keys.typed.isEmpty && popups.popups.count == 1)
        // Stopped.
        await feature.stop()
    }
}
