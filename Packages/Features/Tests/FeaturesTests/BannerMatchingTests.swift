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

    /// A message's banner can take its time: a message answers for one that comes three seconds later, whatever it says.
    /// A message from a while ago doesn't.
    @Test func messagesWaitLonger() {
        // A message.
        var late = BannerMatching()
        // Read.
        late.read(["One"], at: Self.start)
        // Its banner, without its words, and another one.
        late.follow([banner("1", "iMessage"), banner("2", "Not delivered")], at: Self.start + 3)
        // The other one has none.
        #expect(late.strangers(at: Self.start + 5) == ["2"])
        // The same message.
        var old = BannerMatching()
        // Read.
        old.read(["One"], at: Self.start)
        // Something else, when its banner would have been there for long.
        old.follow([banner("1", "Not delivered")], at: Self.start + 5.5)
        // Not for that.
        #expect(old.strangers(at: Self.start + 7.5) == ["1"])
    }

    /// A message whose banner was there doesn't answer for the next one, neither while that banner is on screen nor after
    /// it has left, and with or without its words.
    @Test(arguments: ["One", "iMessage"]) func answersOnce(words: String) {
        // A message.
        var matching = BannerMatching()
        // Read.
        matching.read(["One"], at: Self.start)
        // Its banner.
        matching.follow([banner("1", words)], at: Self.start)
        // Something else, four seconds later.
        matching.follow([banner("1", words), banner("2", "Not delivered")], at: Self.start + 4)
        // The message's banner has left.
        matching.follow([banner("2", "Not delivered")], at: Self.start + 5)
        // The other one still has no message.
        #expect(matching.strangers(at: Self.start + 6) == ["2"])
        // Nor when the first one has been gone for a while.
        matching.follow([banner("2", "Not delivered"), banner("3", "")], at: Self.start + 6)
        // It has two seconds, too.
        #expect(matching.strangers(at: Self.start + 8) == ["2", "3"])
    }

    /// The other way round it's shorter: after two seconds a banner has no message, and one that's read then is for
    /// another banner, unless it has the same words.
    @Test func bannersDoNotWaitAsLong() {
        // Two banners.
        var matching = BannerMatching()
        // On screen.
        matching.follow([banner("1", "Not delivered"), banner("2", "Two")], at: Self.start)
        // Two messages, half a second too late.
        matching.read(["One", "Two"], at: Self.start + 2.5)
        // Only the one with the same words has its banner.
        #expect(matching.strangers(at: Self.start + 2.5) == ["1"])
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
