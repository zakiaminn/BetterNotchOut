// Foundation provides UUID.
import Foundation
// SystemBridge provides the banners.
import SystemBridge
// os provides the lock shared with the thread that looks at the banners.
import os

/// Who shows the news of a macOS banner right now: an island, with a card of its own, or macOS, with the banner.
/// Never both, and never neither.
///
/// Four things make that more than one question:
/// - The card and the banner of the same message don't come at the same time, and the island can go or come back in
///   between. A message is read first, as far as anybody has seen, and its banner came 0.2 to 2.8 seconds later (ten
///   messages on one Mac); the other order is possible. So whoever shows one of them shows the other one too: an answer
///   holds for a while (`patience`) after the last thing that came.
/// - macOS has one window for all banners, so they're hidden together or not at all. While one that macOS shows is on
///   screen, whatever comes next is macOS's as well. That's why all features share one of these.
/// - The island that has the card can go away while the banner is still there. Then the banner comes back.
/// - A feature that hides an app's banners can have a reason not to show something: the app is in front, or a Focus is
///   on, or it's nothing the feature has a card for. Then the banner is all there is, and it stays or comes back.
///
/// It holds no timer. The bridge asks it on its own thread each time the banners change (`hides`), and a feature asks
/// before it shows a card (`takesCard`) or says that it leaves something out (`leaveToMacOS`, `leaveNextToMacOS`). When
/// the answer for what's on screen may be another one, features hear it (`onChange`), have the bridge look again and put
/// away the cards that macOS shows now.
public final class BannerHandover: Sendable {
    /// How the island shows what a banner says.
    public enum Form: Sendable {
        /// As a card of this feature, which comes once and goes after its time. It isn't shown again after the island was
        /// away.
        case card(FeatureID)
        /// As an activity, which is on every island for as long as the banner lasts: a ringing call, an alert that
        /// waits for an answer. It comes back with the island by itself.
        case activity
    }

    /// Who shows what comes as a card.
    private enum Holder: Equatable {
        /// macOS, with its banner.
        case macOS
        /// These islands, with a card.
        case islands(Set<DisplayID>)
    }

    /// A banner that would be a card.
    private struct Shown {
        /// Whose card.
        let feature: FeatureID
        /// Since when it's on screen.
        let since: ContinuousClock.Instant
    }

    /// What there is to remember.
    private struct State {
        /// Who shows the banners on screen and the last thing that came.
        var holder = Holder.macOS
        /// The banners on screen that would be a card on the island, by ID.
        var onScreen: [String: Shown] = [:]
        /// When the last card or banner came.
        var last: ContinuousClock.Instant?
        /// When a feature last left something out.
        var leftOut: [FeatureID: ContinuousClock.Instant] = [:]
        /// When something last came that a feature has no card for, and whose banner is still to come.
        var expected: [FeatureID: ContinuousClock.Instant] = [:]
    }

    /// How long an answer holds after the last thing that came: as long as macOS shows a banner. The card and the
    /// banner of one message aren't that far apart; the slowest banner measured came after 2.8 seconds.
    public static let patience: Duration = .seconds(5)

    /// Where cards can be seen.
    private let reach: IslandReach
    /// The time; tests bring their own.
    private let now: @Sendable () -> ContinuousClock.Instant
    /// Shared by the main thread and the bridge's.
    private let state = OSAllocatedUnfairLock(initialState: State())
    /// Who hears when the answer for what's on screen may be another one.
    @MainActor private var handlers: [UUID: @MainActor () -> Void] = [:]

    /// Creates a handover with nothing on screen.
    /// - Parameters:
    ///   - reach: Where cards can be seen.
    ///   - now: The time.
    public init(reach: IslandReach, now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }) {
        // Kept.
        self.reach = reach
        // Kept.
        self.now = now
    }

    /// Whether the island has everything that's on screen, so macOS's window with the banners can go. The bridge asks
    /// each time the banners change, also when none is left.
    /// - Parameters:
    ///   - banners: All of them.
    ///   - form: How the island shows a banner; nil for one it doesn't show.
    public func hides(_ banners: [ScreenBanner], as form: (ScreenBanner) -> Form?) -> Bool {
        // How each would be shown.
        let forms = banners.map(form)
        // The ones that would be a card, and whose.
        let cards = zip(banners, forms).reduce(into: [String: FeatureID]()) { list, pair in
            // Only those.
            if case .card(let feature) = pair.1 { list[pair.0.id] = feature }
        }
        // Where those can be seen.
        let (here, anywhere) = reach.cardIslands
        // The time.
        let now = now()
        // Who has the cards.
        let holder = state.withLock { state in
            // What left is forgotten.
            state.onScreen = state.onScreen.filter { shown in banners.contains { $0.id == shown.key } }
            // What came.
            let new = cards.filter { state.onScreen[$0.key] == nil }
            // Something did.
            if !new.isEmpty {
                // Whoever has it from now on.
                Self.decide(&state, here: here, anywhere: anywhere, at: now)
                // Its feature has just left it out, so nobody else shows it.
                if new.values.contains(where: {
                    // Whether it may have a card at other times or never has one.
                    Self.isLeftOut(by: $0, state, at: now) || Self.isExpected(by: $0, state, at: now)
                }) {
                    state.holder = .macOS
                }
                // The other half may still come.
                state.last = now
                // On screen.
                for (id, feature) in new { state.onScreen[id] = Shown(feature: feature, since: now) }
            } else if Self.lostItsIsland(state, anywhere: anywhere, at: now) {
                // The cards went away with their island, and the banners are still there.
                state.holder = .macOS
            }
            // Handed back.
            return state.holder
        }
        // One banner that has to stay keeps the whole window there.
        return !banners.isEmpty
            && forms.allSatisfy { form in
                // By how it's shown.
                switch form {
                // Not on the island at all.
                case nil: false
                // On the island that has the cards.
                case .card: holder != .macOS
                // On every island there is.
                case .activity: !anywhere.isEmpty
                }
            }
    }

    /// Runs `handler` when the answer for what's on screen may be another one: the islands changed, or a card that
    /// didn't find one gave the banners back to macOS.
    /// - Parameter handler: Has the bridge look again.
    /// - Returns: The subscription; cancel it to stop.
    @MainActor public func onChange(perform handler: @escaping @MainActor () -> Void) -> ChangeSubscription {
        // Its name.
        let id = UUID()
        // For cards without an island.
        handlers[id] = handler
        // For the islands themselves.
        let islands = reach.onCardChange(perform: handler)
        // Both end together.
        return ChangeSubscription { [weak self] in
            // No more news about the islands.
            islands.cancel()
            // Nor from here.
            self?.handlers[id] = nil
        }
    }

    /// Asks for an island right before a card is shown. When the answer is no, macOS shows the news, so don't show the
    /// card. A banner that was hidden already comes back.
    /// - Parameter feature: Whose card.
    /// - Returns: Whether the card would be seen, and macOS doesn't show the same thing.
    @MainActor public func takesCard(of feature: FeatureID) -> Bool {
        // Where it would go, and where others are.
        let (here, anywhere) = reach.cardIslands
        // The time.
        let now = now()
        // Something of this feature was left out a moment ago. The next banner may be for that or for this, and banners
        // don't say which, so macOS has both.
        if state.withLock({ Self.isLeftOut(by: feature, $0, at: now) }) {
            // This one, too.
            leaveToMacOS(by: feature)
            // No card.
            return false
        }
        // Under the lock, for the bridge's thread.
        let (isTaken, givesBack) = state.withLock { state in
            // Whether the banners on screen are hidden so far.
            let hid = state.holder != .macOS && !state.onScreen.isEmpty
            // Its banner may have come first.
            Self.decide(&state, here: here, anywhere: anywhere, at: now)
            // Its banner may still come.
            state.last = now
            // macOS shows this one, or nobody would see the card: the pointer is on a display whose island is hidden.
            guard state.holder != .macOS, !here.isEmpty else {
                // Together with everything that's on screen.
                state.holder = .macOS
                // No card.
                return (false, hid)
            }
            // That's where it goes.
            state.holder = .islands(here)
            // Show it.
            return (true, false)
        }
        // Every feature has the window move and puts its cards away.
        if givesBack { tellHandlers() }
        // The answer.
        return isTaken
    }

    /// Notes that a feature doesn't show something that just came, for a reason of its own. Its banner is all there is
    /// then: it stays when it comes, and it comes back if it was hidden already. If macOS has no banner for it, nothing
    /// changes for what other features show.
    /// - Parameter feature: The feature, as in `Form.card`.
    @MainActor public func leaveToMacOS(by feature: FeatureID) {
        // The time.
        let now = now()
        // Under the lock, for the bridge's thread.
        let givesBack = state.withLock { state in
            // Its banner may still come.
            state.leftOut[feature] = now
            // Its banner may be there already, and hidden. One that came long ago is for something else.
            guard state.holder != .macOS,
                state.onScreen.values.contains(where: { $0.feature == feature && now - $0.since < Self.patience })
            else { return false }
            // Together with everything that's on screen.
            state.holder = .macOS
            // Until it has left.
            state.last = now
            // Bring it back.
            return true
        }
        // Every feature has the window move and puts its cards away.
        if givesBack { tellHandlers() }
    }

    /// Notes that something came that a feature has no card for, such as a reaction to a message. The feature's banners
    /// that come within `patience` may be for that, so they stay. Unlike `leaveToMacOS`, this doesn't touch what's on
    /// screen already, and it holds back no card: macOS may have no banner for it, or none at all, and then a message that
    /// comes right after it would be seen nowhere.
    /// - Parameter feature: The feature, as in `Form.card`.
    @MainActor public func leaveNextToMacOS(by feature: FeatureID) {
        // The time.
        let now = now()
        // Under the lock, for the bridge's thread.
        state.withLock { $0.expected[feature] = now }
    }

    /// Tells everyone that the answer for what's on screen is another one.
    @MainActor private func tellHandlers() {
        // Everyone; one may stop listening meanwhile.
        for handler in Array(handlers.values) { handler() }
    }

    /// Whether macOS shows a banner that would be a card on the island. A card that's up for it has to go.
    /// - Parameter bannerID: The banner.
    public func isLeftToMacOS(_ bannerID: String) -> Bool {
        // On screen, and not the island's.
        state.withLock { $0.onScreen[bannerID] != nil && $0.holder == .macOS }
    }

    /// Finds out who shows what comes now.
    /// - Parameters:
    ///   - state: What's remembered; its holder changes.
    ///   - here: The islands a card would go to now.
    ///   - anywhere: Every island that shows cards.
    ///   - now: The time.
    private static func decide(
        _ state: inout State, here: Set<DisplayID>, anywhere: Set<DisplayID>, at now: ContinuousClock.Instant
    ) {
        // The cards that just came went away with their island.
        if lostItsIsland(state, anywhere: anywhere, at: now) { state.holder = .macOS }
        // This may be the other half of something that just came, so it goes the same way.
        guard !isFresh(state, at: now) else { return }
        // A banner that macOS shows keeps the window there, so another one can't be hidden.
        guard state.holder != .macOS || state.onScreen.isEmpty else { return }
        // Nothing holds it: an island if there's one, else macOS.
        state.holder = here.isEmpty ? .macOS : .islands(here)
    }

    /// Whether a feature left something out so recently that its banner may still come.
    private static func isLeftOut(by feature: FeatureID, _ state: State, at now: ContinuousClock.Instant) -> Bool {
        // Nothing yet, or a while ago.
        state.leftOut[feature].map { now - $0 < patience } ?? false
    }

    /// Whether something came so recently that a feature has no card for that its banner may still come.
    private static func isExpected(by feature: FeatureID, _ state: State, at now: ContinuousClock.Instant) -> Bool {
        // Nothing yet, or its banner would be there by now.
        state.expected[feature].map { now - $0 < patience } ?? false
    }

    /// Whether something came so recently that its other half may be missing or its banner is still on screen.
    private static func isFresh(_ state: State, at now: ContinuousClock.Instant) -> Bool {
        // Nothing came yet, or a while ago.
        state.last.map { now - $0 < patience } ?? false
    }

    /// Whether the islands with the cards that just came show none any more. After a while it doesn't matter: a card
    /// had its time then, and a banner set to stay until it's closed doesn't come up over a video for it.
    private static func lostItsIsland(
        _ state: State, anywhere: Set<DisplayID>, at now: ContinuousClock.Instant
    ) -> Bool {
        // Only the islands' own cards.
        guard case .islands(let islands) = state.holder else { return false }
        // Recent, and seen nowhere.
        return isFresh(state, at: now) && islands.isDisjoint(with: anywhere)
    }
}
