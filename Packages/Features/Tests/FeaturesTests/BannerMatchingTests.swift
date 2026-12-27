// Foundation provides dates.
import Foundation
// SystemBridge provides the banners.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import MessageReply

/// Which of Messages' banners have a message behind them (NOTI-04).
@Suite("Banners and their messages")
struct BannerMatchingTests {
    /// When the first thing comes.
    private static let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    /// A banner of Messages.
    /// - Parameters:
    ///   - id: Its name.
    ///   - words: What it says.
    private func banner(_ id: String, _ words: String) -> ScreenBanner {
        // From somebody.
        ScreenBanner(id: id, appName: "Messages", title: "+15550100", body: words)
    }

    /// A banner waits two seconds for its message, and says when it's through.
    @Test func waits() {
        // Nothing yet.
        var matching = BannerMatching()
        // Nothing to wait for.
        #expect(matching.nextLook(after: Self.start) == nil)
        // One without a message.
        matching.follow([banner("1", "Not delivered")], at: Self.start)
        // Half a second later.
        #expect(matching.nextLook(after: Self.start + 0.5) == 1.5 && matching.strangers(at: Self.start + 0.5).isEmpty)
        // Its time is up, and nothing else waits. A timer can be early by next to nothing.
        #expect(matching.strangers(at: Self.start + 1.9999) == ["1"])
        // No more timers.
        #expect(matching.nextLook(after: Self.start + 1.9999) == nil && matching.nextLook(after: Self.start + 2) == nil)
        // It has left.
        matching.follow([], at: Self.start + 5)
        // Nobody misses a message.
        #expect(matching.strangers(at: Self.start + 5).isEmpty)
    }

    /// The words decide, also when they come a little after the banner and with a space around them. Other words are for
    /// another message, one for each.
    @Test func comparesWords() {
        // A message, and two banners before it.
        var matching = BannerMatching()
        // The first one has no text yet.
        matching.follow([banner("1", "Not delivered"), banner("2", "")], at: Self.start)
        // Read.
        matching.read(["On my way"], at: Self.start + 1)
        // It could be for either; the first one has it for now.
        #expect(matching.strangers(at: Self.start + 2) == ["2"])
        // The text of the second one is there.
        matching.follow([banner("1", "Not delivered"), banner("2", "On my way\n")], at: Self.start + 2)
        // So the first one has none.
        #expect(matching.strangers(at: Self.start + 2) == ["1"])
        // And only that one can be for something else.
        #expect(matching.doubtful(at: Self.start + 2) == ["1"])
    }

    /// A picture has no words, and neither has a banner that isn't read to the end. That doesn't make them a pair: each
    /// picture answers for one banner.
    @Test func picturesHaveNoWords() {
        // A picture.
        var matching = BannerMatching()
        // Read.
        matching.read([""], at: Self.start)
        // Two banners.
        matching.follow([banner("1", ""), banner("2", "")], at: Self.start + 1)
        // One is left.
        #expect(matching.strangers(at: Self.start + 3) == ["2"])
    }

    /// A message from a while ago doesn't answer for a new banner, unless it has the same words.
    @Test func oldMessagesDoNotCount() {
        // Two messages.
        var matching = BannerMatching()
        // Read.
        matching.read(["One", "Two"], at: Self.start)
        // Three seconds later a late banner and another one.
        matching.follow([banner("1", "Two"), banner("2", "Not delivered")], at: Self.start + 3)
        // The other one has none.
        #expect(matching.strangers(at: Self.start + 5) == ["2"])
    }

    /// A banner that stays until it's closed is still known after many others.
    @Test func remembersWhatStays() {
        // A message.
        var matching = BannerMatching()
        // Read.
        matching.read(["Stays"], at: Self.start)
        // Its banner.
        let stays = banner("stays", "Stays")
        // On screen.
        matching.follow([stays], at: Self.start)
        // Two hundred others, a minute apart.
        for number in 1...200 {
            // The time.
            let now = Self.start + Double(number) * 60
            // One comes.
            matching.follow([stays, banner("\(number)", "")], at: now)
            // And leaves.
            matching.follow([stays], at: now + 5)
        }
        // Nobody asks for its message.
        #expect(matching.strangers(at: Self.start + 100_000).isEmpty)
    }
}
