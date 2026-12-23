// Foundation provides URLs.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// Messages from links and Shortcuts, and the pieces that keep them in check (NOTI-08).
@MainActor
@Suite("Island messages")
struct IslandMessageTests {
    /// The message in a link, or nil when it's refused in any way.
    /// - Parameter link: The link.
    private func read(_ link: String) -> IslandMessage? {
        // Refused links throw or give nothing.
        URL(string: link).flatMap { try? IslandMessage(link: $0) }
    }

    /// A link's parts are decoded.
    @Test func readsLinks() {
        // Everything it can have.
        let message = read("betternotchout://show?title=Hi%20there&message=A%0AB&symbol=star.fill&seconds=2.5")
        // Decoded.
        #expect(message?.title == "Hi there" && message?.text == "A\nB")
        // Kept.
        #expect(message?.symbol == "star.fill" && message?.seconds == 2.5)
        // The least it can have.
        let least = read("BetterNotchOut://Show/?title=Hi")
        // The rest is usual.
        #expect(least?.symbol == IslandMessage.usualSymbol && least?.seconds == IslandMessage.usualDuration)
    }

    /// Links can show a message and nothing else.
    @Test(arguments: [
        // Other things to do.
        "betternotchout://run?title=ls", "betternotchout://open?title=x", "betternotchout://settings",
        // Other places in the link.
        "betternotchout://show/etc/passwd?title=x", "betternotchout:show?title=x", "betternotchout:///show?title=x",
        // Other schemes.
        "https://show?title=x", "file://show?title=x", "javascript:show?title=x",
        // No title, or one of nothing but spaces and invisible characters.
        "betternotchout://show", "betternotchout://show?message=x", "betternotchout://show?title=%20%00%07%0A",
        // Times out of range, or none.
        "betternotchout://show?title=x&seconds=0", "betternotchout://show?title=x&seconds=11",
        "betternotchout://show?title=x&seconds=nan", "betternotchout://show?title=x&seconds=abc",
    ]) func refusesLinks(link: String) {
        // Nothing.
        #expect(read(link) == nil)
    }

    /// The limits are 120 and 500 characters, and 1 to 10 seconds.
    @Test func keepsLimits() throws {
        // A text of a length.
        func text(_ count: Int) -> String { String(repeating: "ü", count: count) }
        // Just right.
        let longest = try IslandMessage(title: text(120), text: text(500), seconds: 10)
        // All of it.
        #expect(longest.title.count == 120 && longest.text.count == 500)
        // One more.
        #expect(throws: IslandMessageError.titleTooLong) { try IslandMessage(title: text(121)) }
        // One more.
        #expect(throws: IslandMessageError.messageTooLong) { try IslandMessage(title: "x", text: text(501)) }
        // Too short.
        #expect(throws: IslandMessageError.badDuration) { try IslandMessage(title: "x", seconds: 0.9) }
        // Not a time.
        #expect(throws: IslandMessageError.badDuration) { try IslandMessage(title: "x", seconds: .infinity) }
        // A bar stays a bar.
        #expect(try IslandMessage(title: "x", progress: 7).progress == 1)
        // Not a number.
        #expect(try IslandMessage(title: "x", progress: .nan).progress == nil)
        // Every limit has words.
        for error in [IslandMessageError.noTitle, .titleTooLong, .messageTooLong, .badDuration, .notAllowed, .tooMany] {
            // A sentence.
            #expect(error.errorDescription?.isEmpty == false)
        }
    }

    /// Invisible characters go, and names of symbols can't be anything else.
    @Test func cleansText() throws {
        // A bell, an escape code, a turned-around file name and a second line.
        let message = try IslandMessage(title: "a\u{07}b\u{1B}[31mc\nd \u{202E}gpj.exe", text: "1\r\n2\t3")
        // Plain.
        #expect(message.title == "ab[31mc d gpj.exe" && message.text == "1\n2 3")
        // Not symbols.
        for name in ["../../etc/passwd", "no.such.symbol", "Star", "", String(repeating: "a", count: 5_000)] {
            // The usual one.
            #expect(try IslandMessage(title: "x", symbol: name).symbol == IslandMessage.usualSymbol)
        }
    }

    /// The popup says where it came from, waits during a Focus, and has room for everything.
    @Test func becomesAPopup() throws {
        // Long.
        let message = try IslandMessage(
            title: String(repeating: "a", count: 120), text: String(repeating: "b", count: 500), progress: 0.5)
        // Its popup.
        let popup = message.popup(from: .link)
        // News that can wait.
        #expect(popup.alert == .links && popup.importance == .notice && popup.duration == 4)
        // Higher than a short one.
        #expect(try popup.card?.size.height ?? 0 > IslandMessageCard.size(for: IslandMessage(title: "x")).height)
        // Different for each.
        #expect(
            Set([IslandMessage.Source.link, .shortcut, .program].map(\.label)).count == 3)
    }

    /// Nothing gets through while the feature is off, and not too much while it's on.
    @Test func asksTheFeature() async throws {
        // An app that has been running for long.
        let center = IslandMessageCenter { false }
        // What was shown.
        var shown: [String] = []
        // A link.
        let link = try #require(URL(string: "betternotchout://show?title=Hi"))
        // While off.
        center.open(link)
        // From Shortcuts, which says so.
        await #expect(throws: IslandMessageError.notAllowed) { try await center.run(IslandMessage(title: "Hi")) }
        // On.
        let allowed = center.allow { message, source in shown.append("\(message.title) \(source)") }
        // The one from before is gone.
        #expect(shown.isEmpty)
        // Both ways.
        center.open(link)
        // From Shortcuts.
        try await center.run(IslandMessage(title: "Ho"))
        // Shown.
        #expect(shown == ["Hi link", "Ho shortcut"])
        // Many.
        for _ in 0..<50 { center.open(link) }
        // A few.
        #expect(shown.count == 5)
        // Said.
        await #expect(throws: IslandMessageError.tooMany) { try await center.run(IslandMessage(title: "Hi")) }
        // Off.
        allowed.cancel()
        // Said.
        await #expect(throws: IslandMessageError.notAllowed) { try await center.run(IslandMessage(title: "Hi")) }
    }

    /// The link that starts the app shows once the feature is ready.
    @Test func waitsForTheStart() async throws {
        // Just started.
        var isStarting = true
        // Its center.
        let center = IslandMessageCenter { isStarting }
        // What was shown.
        var shown: [String] = []
        // Two links; the last one counts.
        for title in ["One", "Two"] {
            // Before the feature.
            center.open(try #require(URL(string: "betternotchout://show?title=\(title)")))
        }
        // The feature.
        let allowed = center.allow { message, _ in shown.append(message.title) }
        // Shown.
        #expect(shown == ["Two"])
        // Off again.
        allowed.cancel()
        // One more.
        center.open(try #require(URL(string: "betternotchout://show?title=Three")))
        // The user turns the feature on much later.
        isStarting = false
        // Too late for that one.
        _ = center.allow { message, _ in shown.append(message.title) }
        // Not shown.
        #expect(shown == ["Two"])
    }

    /// A burst passes, then only so many per second.
    @Test func limitsTheRate() {
        // A clock.
        let start = ContinuousClock.now
        // Three, then one each two seconds.
        var limit = RateLimit(burst: 3, perSecond: 0.5, now: start)
        // The burst.
        let burst = (0..<5).map { _ in limit.take(now: start) }
        // Half of one isn't one.
        let early = limit.take(now: start + .seconds(1))
        // One.
        let later = [limit.take(now: start + .seconds(2)), limit.take(now: start + .seconds(2))]
        // After a long pause.
        let rested = (0..<5).map { _ in limit.take(now: start + .seconds(600)) }
        // As allowed.
        #expect(burst == [true, true, true, false, false] && !early && later == [true, false])
        // Never more than the burst.
        #expect(rested == [true, true, true, false, false])
    }

    /// Waits until something is so, for ten seconds at most.
    /// - Parameter condition: What to wait for.
    private func wait(until condition: () -> Bool) async {
        // Tries, not time: a busy Mac makes each one longer.
        for _ in 0..<1_000 where !condition() {
            // A moment.
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// A value counts once it held; a short change doesn't.
    @Test func steadiesSignals() async throws {
        // What was told.
        var told: [Int] = []
        // The signal.
        let signal = SteadySignal(0) { told.append($0) }
        // A change that would take long.
        signal.set(1, after: .seconds(60))
        // Back before it counted.
        signal.set(0, after: .seconds(60))
        // Another one, said twice.
        signal.set(2, after: .milliseconds(20))
        // The same.
        signal.set(2, after: .seconds(60))
        // However busy the Mac is.
        await wait { !told.isEmpty }
        // Only the one that held.
        #expect(told == [2] && signal.value == 2)
        // Taken at once.
        signal.reset(to: 5)
        // Without a word.
        #expect(told == [2] && signal.value == 5)
    }

    /// Our own camera counts a moment longer than we use it.
    @Test func remembersOwnCamera() async throws {
        // A short grace.
        let camera = OwnCameraUse(grace: .milliseconds(30))
        // Told how often.
        var ends = 0
        // Follow it.
        let following = camera.observe { ends += 1 }
        // Not used: nothing ends.
        camera.end()
        // On, off, and on again quickly.
        camera.begin()
        // Off.
        camera.end()
        // On.
        camera.begin()
        // Long enough.
        try await Task.sleep(for: .milliseconds(100))
        // Still on.
        #expect(camera.isInUse && ends == 0)
        // Off.
        camera.end()
        // Not yet.
        #expect(camera.isInUse)
        // However busy the Mac is.
        await wait { !camera.isInUse }
        // Over.
        #expect(!camera.isInUse && ends == 1)
        // Nobody follows.
        following.cancel()
    }
}
