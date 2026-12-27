// CoreGraphics provides CGPoint and CGRect.
import CoreGraphics
// SystemBridge provides the banners.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// os provides a lock for the made-up clock and pointer.
import os

// The module under test.
@testable import NotchKit

/// The feature whose cards these are, unless a test says otherwise.
private let messages: FeatureID = "messageReply"

/// Who shows the news of a macOS banner: an island or macOS, never both and never neither.
@MainActor
@Suite("Banner handover")
struct BannerHandoverTests {
    /// A handover with made-up islands, pointer and clock.
    @MainActor private final class Rig {
        /// The time, which only the test moves.
        private let clock = OSAllocatedUnfairLock(initialState: ContinuousClock.now)
        /// The display the pointer is on: 1 or 2.
        private let pointer = OSAllocatedUnfairLock(initialState: 1)
        /// The note about the islands.
        private let reach: IslandReach
        /// The handover under test.
        let handover: BannerHandover

        /// Islands on some displays.
        /// - Parameter islands: The displays whose island shows.
        init(islands: Set<DisplayID> = [1]) {
            // Each display is 100 points wide.
            reach = IslandReach(pointer: { [pointer] in CGPoint(x: pointer.withLock { $0 } * 100 + 50, y: 50) })
            // With the test's clock.
            handover = BannerHandover(reach: reach, now: { [clock] in clock.withLock { $0 } })
            // As they are.
            show(islands)
        }

        /// Shows these islands and hides the others; popups follow the pointer.
        /// - Parameter islands: The displays whose island shows.
        func show(_ islands: Set<DisplayID>) {
            // Two displays, each with its own island.
            reach.update(
                [1, 2].map { id in
                    // Its place and its island.
                    .init(
                        frame: CGRect(x: Int(id) * 100, y: 0, width: 100, height: 100), showsLevels: true,
                        cardIslands: islands.intersection([id]))
                })
        }

        /// Puts the pointer on a display.
        func point(at display: Int) { pointer.withLock { $0 = display } }

        /// Lets time pass.
        func wait(_ time: Duration) { clock.withLock { $0 += time } }

        /// Whether banners that would be cards are hidden while these are on screen.
        /// - Parameter ids: The banners.
        func hides(_ ids: String...) -> Bool {
            // As the bridge asks.
            handover.hides(ids.map { ScreenBanner(id: $0, appName: "Messages", title: "") }) { _ in .card(messages) }
        }
    }

    /// With an island there, it has the news; without one, macOS does.
    @Test func followsTheIsland() {
        // On screen.
        let rig = Rig()
        // The card is shown, the banner isn't.
        #expect(rig.handover.takesCard(of: messages) && rig.hides("1") && !rig.handover.isLeftToMacOS("1"))
        // It left, and a video starts.
        #expect(!rig.hides())
        // A while later.
        rig.wait(.seconds(60))
        // Hidden.
        rig.show([])
        // The banner is shown, the card isn't.
        #expect(!rig.hides("2") && !rig.handover.takesCard(of: messages) && rig.handover.isLeftToMacOS("2"))
        // It left.
        #expect(!rig.hides())
        // A while later.
        rig.wait(.seconds(60))
        // The video is over.
        rig.show([1])
        // The island's again, at once.
        #expect(rig.hides("3") && rig.handover.takesCard(of: messages))
    }

    /// The island comes back between a message's two halves: whoever has the first half has the second one too.
    @Test func comesBackInBetween() {
        // The message is read first.
        let read = Rig(islands: [])
        // No card.
        #expect(!read.handover.takesCard(of: messages))
        // A moment later the video is over.
        read.wait(.seconds(1))
        // Back.
        read.show([1])
        // Its banner comes a second later, and stays, also when the bridge looks again.
        read.wait(.seconds(1))
        // Shown.
        #expect(!read.hides("1") && !read.hides("1"))
        // The banner comes first.
        let slid = Rig(islands: [])
        // Shown.
        #expect(!slid.hides("1"))
        // Back.
        slid.show([1])
        // It stays on screen instead of vanishing while it's read.
        #expect(!slid.hides("1"))
        // The message is read now: no card, or it would be there twice.
        #expect(!slid.handover.takesCard(of: messages))
        // Another one comes while the first banner is up: macOS has one window for both.
        slid.wait(.seconds(4))
        // Shown.
        #expect(!slid.hides("1", "2") && !slid.handover.takesCard(of: messages))
        // Both have left.
        #expect(!slid.hides())
        // Nothing new for a while.
        slid.wait(BannerHandover.patience)
        // The island's again.
        #expect(slid.handover.takesCard(of: messages) && slid.hides("3"))
    }

    /// The island goes away between a message's two halves, or right after them: the banner is shown.
    @Test func goesInBetween() {
        // The card is up.
        let shown = Rig()
        // On the island.
        #expect(shown.handover.takesCard(of: messages))
        // A video starts.
        shown.show([])
        // Its banner comes, and stays.
        #expect(!shown.hides("1") && shown.handover.isLeftToMacOS("1"))
        // The banner is hidden, and its card isn't there yet.
        let hidden = Rig()
        // Off screen.
        #expect(hidden.hides("1"))
        // A video starts, and the bridge looks again.
        hidden.show([])
        // Back on screen.
        #expect(!hidden.hides("1"))
        // The message is read now.
        #expect(!hidden.handover.takesCard(of: messages))
        // Both were there.
        let both = Rig()
        // On the island only.
        #expect(both.handover.takesCard(of: messages) && both.hides("1"))
        // Two seconds later a video starts.
        both.wait(.seconds(2))
        // Hidden.
        both.show([])
        // macOS shows it for the rest of its time, and the card has to go.
        #expect(!both.hides("1") && both.handover.isLeftToMacOS("1"))
        // The island comes right back.
        both.show([1])
        // The banner stays.
        #expect(!both.hides("1"))
    }

    /// A banner that stays until it's closed isn't brought up by a video long after its card was shown. Something new
    /// brings it up, because macOS has one window for all.
    @Test func oldOnesStayAway() {
        // On the island.
        let rig = Rig()
        // Hidden, and never closed.
        #expect(rig.handover.takesCard(of: messages) && rig.hides("old"))
        // Much later.
        rig.wait(.seconds(3600))
        // A video starts.
        rig.show([])
        // It had its card.
        #expect(rig.hides("old"))
        // A new one comes: that has to be seen.
        #expect(!rig.hides("old", "new") && !rig.handover.takesCard(of: messages))
    }

    /// With two displays only the island that gets the card counts, and the pointer may move between a message's two
    /// halves.
    @Test func twoDisplays() {
        // A video on the first display, with the pointer on the second.
        let rig = Rig(islands: [2])
        // There.
        rig.point(at: 2)
        // The card is up there.
        #expect(rig.handover.takesCard(of: messages))
        // The pointer goes to the video.
        rig.point(at: 1)
        // The banner is hidden all the same: the card is still there.
        #expect(rig.hides("1"))
        // A while later.
        rig.wait(.seconds(10))
        // Left.
        #expect(!rig.hides())
        // A new one, with the pointer on the video: macOS shows it.
        #expect(!rig.hides("2") && !rig.handover.takesCard(of: messages))
        // A while later.
        rig.wait(.seconds(10))
        // Left.
        #expect(!rig.hides())
        // The banner comes while the pointer is on the second display.
        rig.point(at: 2)
        // Hidden for the card that's to come.
        #expect(rig.hides("3"))
        // The pointer goes to the video before the message is read, so its card would be seen nowhere.
        rig.point(at: 1)
        // Whether the features were told.
        var isTold = false
        // To have the bridge look again.
        let subscription = rig.handover.onChange { isTold = true }
        // No card.
        #expect(!rig.handover.takesCard(of: messages) && isTold)
        // Back on screen.
        #expect(!rig.hides("3"))
        // Done.
        subscription.cancel()
        // The other display's video doesn't matter to a card that's up.
        let other = Rig(islands: [1, 2])
        // On the first display.
        #expect(other.handover.takesCard(of: messages) && other.hides("1"))
        // The second one is hidden.
        other.show([1])
        // Still hidden.
        #expect(other.hides("1"))
        // Now the first one, and the second one is back.
        other.show([2])
        // The card isn't on that one.
        #expect(!other.hides("1"))
    }

    /// An activity is on every island and comes back with it by itself, so its banner follows at once, for as long as it
    /// lasts and wherever the pointer is.
    @Test func activitiesFollowAtOnce() {
        // A call.
        let call = [ScreenBanner(id: "call", appName: "FaceTime", title: "")]
        // A video on the first display, where the pointer is.
        let rig = Rig(islands: [2])
        // It rings on the second one.
        #expect(rig.handover.hides(call) { _ in .activity })
        // That one goes too.
        rig.show([])
        // macOS shows it.
        #expect(!rig.handover.hides(call) { _ in .activity })
        // Back.
        rig.show([1])
        // Hidden again while it rings.
        #expect(rig.handover.hides(call) { _ in .activity })
        // A message comes while the call rings.
        #expect(
            rig.handover.hides(call + [ScreenBanner(id: "1", appName: "Messages", title: "")]) { banner in
                // Each in its way.
                banner.id == "call" ? .activity : .card(messages)
            })
        // One that isn't shown here keeps the window there.
        #expect(
            !rig.handover.hides(call + [ScreenBanner(id: "2", appName: "Mail", title: "")]) { banner in
                // Not at all.
                banner.id == "call" ? .activity : nil
            })
        // Nothing is on screen: nothing to hide.
        #expect(!rig.handover.hides([]) { _ in .activity })
    }

    /// A feature leaves a message out, before or after its banner: the banner is shown, and so is what comes right after
    /// it. A while later the island has the feature's news again.
    @Test(arguments: [true, false]) func leftOut(isReadFirst: Bool) {
        // On screen.
        let rig = Rig()
        // Whether the features were told.
        var isTold = false
        // To have the bridge look again.
        let subscription = rig.handover.onChange { isTold = true }
        // The message is read, or its banner comes and is hidden.
        if isReadFirst { rig.handover.leaveToMacOS(by: messages) } else { #expect(rig.hides("1")) }
        // A second and a half later.
        rig.wait(.milliseconds(1500))
        // Read now.
        if !isReadFirst { rig.handover.leaveToMacOS(by: messages) }
        // Shown, also when the bridge looks again.
        #expect(!rig.hides("1") && !rig.hides("1") && rig.handover.isLeftToMacOS("1"))
        // Only a banner that was hidden has to come back.
        #expect(isTold == !isReadFirst)
        // Another message comes, which could be on the island. Nobody knows which one the next banner is for.
        #expect(!rig.handover.takesCard(of: messages) && !rig.hides("1", "2"))
        // Both have left.
        #expect(!rig.hides())
        // A while later.
        rig.wait(BannerHandover.patience)
        // The island's again.
        #expect(rig.handover.takesCard(of: messages) && rig.hides("3"))
        // Done.
        subscription.cancel()
    }

    /// What a feature leaves out only matters to its own banners: without one, the island goes on showing what others
    /// have to say.
    @Test func leftOutByOneFeature() {
        // On screen.
        let rig = Rig()
        // A message is left out.
        rig.handover.leaveToMacOS(by: messages)
        // Mail's.
        let mail = ScreenBanner(id: "mail", appName: "Mail", title: "")
        // On the island.
        #expect(rig.handover.hides([mail]) { _ in .card("notifications") })
        // With its card.
        #expect(rig.handover.takesCard(of: "notifications"))
        // Another message has no card that would be there for a moment, until a banner comes for either of the two.
        #expect(!rig.handover.takesCard(of: messages))
        // Mail's banner isn't touched by that.
        #expect(rig.handover.hides([mail]) { _ in .card("notifications") })
        // The message's banner comes after all.
        let both = [mail, ScreenBanner(id: "1", appName: "Messages", title: "")]
        // macOS has one window for both.
        #expect(
            !rig.handover.hides(both) { banner in
                // Each its own.
                .card(banner.id == "mail" ? "notifications" : messages)
            })
        // So Mail's card has to go.
        #expect(rig.handover.isLeftToMacOS("mail") && rig.handover.isLeftToMacOS("1"))
    }

    /// A hidden banner that stays until it's closed had its card long ago, so a message that's left out doesn't bring it
    /// up. The message's own banner does.
    @Test func leftOutLongAfterAnother() {
        // On the island.
        let rig = Rig()
        // Hidden, and never closed.
        #expect(rig.handover.takesCard(of: messages) && rig.hides("old"))
        // An hour later.
        rig.wait(.seconds(3600))
        // The user writes in Messages, and an answer comes there.
        rig.handover.leaveToMacOS(by: messages)
        // Still hidden.
        #expect(rig.hides("old") && !rig.handover.isLeftToMacOS("old"))
        // Somebody else writes.
        #expect(!rig.hides("old", "new"))
    }

    /// Something came that has no card, and its banner is still to come: that banner stays from the start. What's on
    /// screen isn't touched, and a message that comes right after it still has a card, because macOS may have no banner
    /// for either of the two.
    @Test func leavesTheNext() {
        // On screen.
        let rig = Rig()
        // Whether the features were told.
        var isTold = false
        // To have the bridge look again.
        let subscription = rig.handover.onChange { isTold = true }
        // A message on the island.
        #expect(rig.handover.takesCard(of: messages) && rig.hides("1"))
        // A reaction.
        rig.handover.leaveNextToMacOS(by: messages)
        // Nothing changes.
        #expect(rig.hides("1") && !rig.handover.isLeftToMacOS("1") && !isTold)
        // Another message has its card.
        #expect(rig.handover.takesCard(of: messages))
        // Three seconds later; that's how long a banner can take.
        rig.wait(.seconds(3))
        // Mail's banner is something else.
        let mail = [ScreenBanner(id: "mail", appName: "Mail", title: "")]
        // On the island.
        #expect(
            rig.handover.hides([ScreenBanner(id: "1", appName: "Messages", title: "")] + mail) { banner in
                // Each its own.
                .card(banner.id == "mail" ? "notifications" : messages)
            })
        // The reaction's banner.
        #expect(!rig.hides("1", "2"))
        // Both are macOS's: there's one window.
        #expect(rig.handover.isLeftToMacOS("2") && rig.handover.isLeftToMacOS("1"))
        // They've left.
        #expect(!rig.hides())
        // A while later.
        rig.wait(BannerHandover.patience)
        // Another one, which has no banner.
        rig.handover.leaveNextToMacOS(by: messages)
        // Longer than a banner takes.
        rig.wait(BannerHandover.patience)
        // The next banner is for something else.
        #expect(rig.hides("3") && rig.handover.takesCard(of: messages))
        // Done.
        subscription.cancel()
    }

    /// Every order of a message's two halves and of the island going and coming back: at no time are the card and the
    /// banner both seen, and together they're there for three seconds at least.
    @Test func everyOrder() {
        // In half seconds: the message is read, the banner slides in, and the island changes twice.
        for (read, slid, first, second) in Self.orders {
            // It's there at the start, or not.
            for startsVisible in [true, false] {
                // The case, for a failure.
                let name = "read \(read), banner \(slid), island \(startsVisible) until \(first), again at \(second)"
                // The island.
                let rig = Rig(islands: startsVisible ? [1] : [])
                // Whether it's there now.
                var isVisible = startsVisible
                // Whether the card is on it, and until when.
                var card: Int?
                // For how many half seconds something was seen.
                var seen = 0
                // Ten seconds.
                for time in 0...20 {
                    // It goes or comes back.
                    if time == first || time == second {
                        // The other way.
                        isVisible.toggle()
                        // Noted.
                        rig.show(isVisible ? [1] : [])
                    }
                    // The message is read: a card for eight seconds, if the island takes it.
                    if time == read, rig.handover.takesCard(of: messages) { card = time + 16 }
                    // macOS has the banner for five seconds.
                    let hasBanner = time >= slid && time < slid + 10
                    // The bridge looks at each change.
                    let isHidden = hasBanner ? rig.hides("1") : rig.hides()
                    // A card that macOS shows now is put away.
                    if rig.handover.isLeftToMacOS("1") { card = nil }
                    // What can be seen.
                    let seesCard = isVisible && card.map { time < $0 } ?? false
                    // The other one.
                    let seesBanner = hasBanner && !isHidden
                    // Never both.
                    #expect(!(seesCard && seesBanner), "\(name): both at \(time)")
                    // One of them.
                    if seesCard || seesBanner { seen += 1 }
                    // The clock.
                    rig.wait(.milliseconds(500))
                }
                // Never neither. The shortest is a card that comes two seconds after its banner and goes with the
                // island when macOS takes the banner away as well.
                #expect(seen >= 6, "\(name): seen for \(seen) half seconds")
            }
        }
    }

    /// The same for a message that its feature leaves out, and for something that has no card, such as a reaction:
    /// whatever the island does, the banner is seen for three seconds at least, and once it's seen it stays.
    @Test(arguments: [false, true]) func everyOrderLeftOut(isNotice: Bool) {
        // In half seconds, as above.
        for (read, slid, first, second) in Self.orders {
            // It's there at the start, or not.
            for startsVisible in [true, false] {
                // The case, for a failure.
                let name = "read \(read), banner \(slid), island \(startsVisible) until \(first), again at \(second)"
                // The island.
                let rig = Rig(islands: startsVisible ? [1] : [])
                // Whether it's there now.
                var isVisible = startsVisible
                // When the banner was seen.
                var seen: [Int] = []
                // Ten seconds.
                for time in 0...20 {
                    // It goes or comes back.
                    if time == first || time == second {
                        // The other way.
                        isVisible.toggle()
                        // Noted.
                        rig.show(isVisible ? [1] : [])
                    }
                    // It's read, and left out.
                    if time == read {
                        // A reaction whose banner isn't there yet only names the next one.
                        if isNotice, slid >= read {
                            // Not what's there.
                            rig.handover.leaveNextToMacOS(by: messages)
                        } else {
                            // What's there, too.
                            rig.handover.leaveToMacOS(by: messages)
                        }
                    }
                    // macOS has the banner for five seconds.
                    let hasBanner = time >= slid && time < slid + 10
                    // The bridge looks at each change.
                    let isHidden = hasBanner ? rig.hides("1") : rig.hides()
                    // Seen.
                    if hasBanner, !isHidden { seen.append(time) }
                    // The clock.
                    rig.wait(.milliseconds(500))
                }
                // From when both halves are there until macOS takes it away, without a gap.
                #expect(seen.suffix(slid + 10 - max(read, slid)) == Array(max(read, slid)..<slid + 10)[...], "\(name)")
                // Long enough to read.
                #expect(seen.count >= 6, "\(name): seen for \(seen.count) half seconds")
            }
        }
    }

    /// The orders for `everyOrder`: the banner comes up to three seconds after the message was read or up to two before
    /// it, and the island changes in the first six.
    private static var orders: [(read: Int, slid: Int, first: Int, second: Int)] {
        // One half comes at once, the other one later.
        let halves = (0...6).map { (0, $0) } + (1...4).map { ($0, 0) }
        // Each with every pair of changes.
        return halves.flatMap { read, slid in
            // The first one.
            (0...12).flatMap { first in
                // And a later one, the last of which never comes.
                (first + 1...13).map { (read, slid, first, $0 == 13 ? 99 : $0) }
            }
        }
    }
}
