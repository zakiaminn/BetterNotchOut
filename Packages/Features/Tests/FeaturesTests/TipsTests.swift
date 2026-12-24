// Foundation provides dates.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature's services.
@testable import NotchKit
// The feature under test.
@testable import Tips

/// Tests for the tips (CORE-14).
@MainActor
@Suite("Tips")
struct TipsTests {
    /// A calendar that doesn't depend on this Mac.
    private static let calendar: Calendar = {
        // The usual one.
        var calendar = Calendar(identifier: .gregorian)
        // At Greenwich.
        calendar.timeZone = .gmt
        // Ready.
        return calendar
    }()

    /// A time on a day in 2026.
    /// - Parameters:
    ///   - day: The day of January.
    ///   - hour: The hour.
    private static func time(_ day: Int, _ hour: Int) -> Date {
        // Always a real one.
        calendar.date(from: DateComponents(year: 2026, month: 1, day: day, hour: hour)) ?? .distantPast
    }

    /// Two tips for one app each, and two for anywhere.
    private static let tips = [
        Tip.feature("builds", systemImage: "a", title: "Builds", detail: "", apps: ["xcode"]),
        Tip.feature("words", systemImage: "b", title: "Words", detail: "", apps: ["editor"]),
        Tip(id: "displays", systemImage: "c", title: "Displays", detail: "", place: "island", displays: 2),
        Tip(id: "guide", systemImage: "d", title: "Guide", detail: "", place: "guide"),
    ]

    /// One a day, and not one at midnight after one in the evening.
    @Test func oneADay() {
        // The question.
        func isDue(_ last: Date?, _ now: Date) -> Bool {
            TipEngine.isDue(last: last, now: now, calendar: Self.calendar)
        }
        // The first.
        #expect(isDue(nil, Self.time(5, 9)))
        // The same day.
        #expect(!isDue(Self.time(5, 1), Self.time(5, 23)))
        // Another day, but only two hours later.
        #expect(!isDue(Self.time(5, 23), Self.time(6, 1)))
        // The next morning.
        #expect(isDue(Self.time(5, 20), Self.time(6, 9)))
        // The clock was wrong before.
        #expect(isDue(Self.time(20, 9), Self.time(6, 9)))
    }

    /// What the user is doing decides, then what's left.
    @Test func choosesByWhatTheUserDoes() {
        // In the editor.
        var facts = TipFacts(app: "editor", now: Self.time(5, 9))
        // The question.
        func next() -> String? { TipEngine.next(from: Self.tips, facts: facts, calendar: Self.calendar)?.id }
        // Its own tip, though it's not the first.
        #expect(next() == "words")
        // The user has that feature already.
        facts.isOn = { $0 == "words" }
        // One for anywhere, and not the one for two displays.
        #expect(next() == "guide")
        // With two displays.
        facts.displays = 2
        // That one comes first.
        #expect(next() == "displays")
        // Both were shown.
        facts.seen = ["displays", "guide"]
        // Nothing left that fits.
        #expect(next() == nil)
        // Another app.
        facts.app = "xcode"
        // Its own.
        #expect(next() == "builds")
    }

    /// General tips keep a longer pause than those that fit the moment.
    @Test func generalTipsAreRare() {
        // One was shown yesterday.
        var facts = TipFacts(app: "mail", last: Self.time(5, 9), now: Self.time(6, 10))
        // The question.
        func next() -> String? { TipEngine.next(from: Self.tips, facts: facts, calendar: Self.calendar)?.id }
        // Too soon for a general one.
        #expect(next() == nil)
        // In Xcode there's something fitting.
        facts.app = "xcode"
        // So that's fine.
        #expect(next() == "builds")
        // Four days later.
        (facts.app, facts.now) = ("mail", Self.time(9, 10))
        // Now a general one.
        #expect(next() == "guide")
    }

    /// Shows one tip, remembers it, and leads to its switch; busy users see nothing and miss nothing.
    @Test func showsOnlyInQuietMoments() async throws {
        // The services.
        let harness = FeatureHarness(TipsFeature.id)
        // What the Mac answers.
        @MainActor final class Mac {
            /// Whether the user is in a call.
            var isBusy = true
            /// The time.
            var now = TipsTests.time(5, 9)
        }
        // In a call.
        let mac = Mac()
        // The feature with its answers.
        let feature = TipsFeature(
            context: harness.context,
            environment: TipEnvironment(
                app: { "com.apple.dt.Xcode" }, displays: { 1 }, isBusy: { mac.isBusy }, now: { mac.now },
                settling: .milliseconds(1)))
        // On.
        try await feature.start()
        // During the call.
        await feature.look()
        // Nothing, and nothing's used up.
        #expect(harness.said.isEmpty && harness.settings[TipSettings.seen].isEmpty)
        // The call is over.
        mac.isBusy = false
        // Another look.
        await feature.look()
        // The tip for Xcode.
        #expect(harness.settings[TipSettings.seen] == ["xcodeBuilds"])
        // On the island.
        #expect(harness.said.count == 1)
        // Later that day.
        mac.now = Self.time(5, 18)
        // Again.
        await feature.look()
        // Not a second one.
        #expect(harness.said.count == 1)
        // The next day the app has nothing new for Xcode, and general tips wait.
        mac.now = Self.time(6, 18)
        // Again.
        await feature.look()
        // Still one.
        #expect(harness.said.count == 1)
        // Off.
        await feature.stop()
        // Nothing left behind.
        #expect(harness.context.resources.isEmpty)
    }

    /// Going to another app is what makes it look, once the user has settled there.
    @Test func looksAfterAnAppChange() async throws {
        // The services.
        let harness = FeatureHarness(TipsFeature.id)
        // A quiet Mac.
        let feature = TipsFeature(
            context: harness.context,
            environment: TipEnvironment(
                app: { "com.apple.Terminal" }, displays: { 1 }, isBusy: { false }, now: { Self.time(5, 9) },
                settling: .milliseconds(1)))
        // On.
        try await feature.start()
        // The terminal comes to the front.
        feature.appChanged()
        // Its tip.
        #expect(await harness.eventually { harness.settings[TipSettings.seen] == ["longCommands"] })
        // Off.
        await feature.stop()
        // Nothing left behind.
        #expect(harness.context.resources.isEmpty)
    }

    /// Every tip has its own name.
    @Test func tipsAreDistinct() {
        // Their names.
        #expect(Set(Tip.all.map(\.id)).count == Tip.all.count)
        // Words for each.
        #expect(Tip.all.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty })
    }
}
