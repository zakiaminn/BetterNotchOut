// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The code under test.
@testable import SystemBridge

/// Emoji names from the system's list and from the Unicode tables.
@Suite("Emoji names")
struct EmojiNamesTests {
    /// The system's list, in the user's language first and English after it.
    @Test func systemNames() async {
        // A German user.
        let names = await SystemEmojiNames(languages: ["de-DE"], isKilled: { false }).names()
        // Plenty, wherever they came from.
        #expect(names.count > 1000)
        // English is always there.
        #expect(names["🍕"]?.last?.contains("pizza") == true)
    }

    /// Turned off, the public tables still name the common ones and flags.
    @Test func unicodeFallback() async {
        // The kill switch is on.
        let names = await SystemEmojiNames(isKilled: { true }).names()
        // Enough to be useful.
        #expect(names.count > 1000)
        // One of each kind.
        #expect(names["😀"] == ["grinning face"] && names["🇨🇦"] == ["flag of Canada"])
        // No stray flag letters or skin tones.
        #expect(names["🏽"] == nil && names["🇨"] == nil)
    }
}
