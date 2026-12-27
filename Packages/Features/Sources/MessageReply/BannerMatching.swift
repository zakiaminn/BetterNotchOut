// Foundation provides dates.
import Foundation
// NotchKit knows how far apart a message and its banner come.
import NotchKit
// SystemBridge provides the banners.
import SystemBridge

/// Finds the banners of Messages that no message was read for (NOTI-04). They say something the island doesn't show: that
/// somebody reacted to a message, or that one wasn't delivered.
///
/// A banner doesn't say which message it's for, so this compares:
/// - A banner with the same words as a message is that message's, however often macOS shows it.
/// - The words can differ: macOS can hide them or write them in its own way, and a picture has none. So each message
///   that's left answers for one other banner that came at about the same time, the first one first.
///
/// "About the same time" isn't the same in both directions. A message is read first, as far as anybody has seen, and
/// its banner took up to 2.8 seconds, so a message waits for `time`, with room for a slower Mac. A banner only waits for
/// `delay`: it's on screen for no longer than `time`, and if it has no message it's still to be read.
///
/// What's left after `delay` has no message. A normal message that's read later than that is in macOS's banner then, and
/// isn't shown on the island as well. Nothing of the words is kept, only a number to tell them apart.
struct BannerMatching {
    /// Which message a banner is for.
    private enum Match {
        /// None that was read.
        case none
        /// Probably one that was read at about the same time.
        case likely
        /// The one with the same words.
        case sure
    }

    /// A banner that came.
    private struct Banner {
        /// Notification Center's identifier for it.
        let id: String
        /// Its text, as a number; nil without one.
        var words: Int?
        /// When it came first. One that's back, because the user had Notification Center open, isn't news.
        let cameAt: Date
        /// How sure its message is.
        var match = Match.none
        /// Its message, by number; several when they say the same. They stay its own when it has left.
        var messages: Set<Int> = []
    }

    /// A message that was read.
    private struct Message {
        /// Counted from the first one.
        let number: Int
        /// What it says, as a number; nil for a picture alone.
        let words: Int?
        /// When it was read.
        let readAt: Date
    }

    /// How long a banner waits for its message, in seconds.
    private static let delay: TimeInterval = 2
    /// How long a banner is on screen, in seconds. After that it's decided what it's for. A message waits as long for its
    /// banner.
    private static let time = BannerHandover.patience / .seconds(1)
    /// How far a timer and a date may differ, in seconds.
    private static let tolerance = 0.01
    /// How many banners that have left are remembered.
    private static let limit = 50

    /// The banners that came, oldest first.
    private var banners: [Banner] = []
    /// The ones on screen now, by ID.
    private var onScreen: Set<String> = []
    /// The messages read a moment ago, oldest first.
    private var messages: [Message] = []
    /// How many messages were read.
    private var count = 0

    /// Notes which banners are on screen.
    /// - Parameters:
    ///   - list: Messages' own ones.
    ///   - now: The time.
    mutating func follow(_ list: [ScreenBanner], at now: Date) {
        // The ones there are.
        onScreen = Set(list.map(\.id))
        // Each.
        for banner in list {
            // Its text.
            let words = Self.number(of: banner.body)
            // Known: the text may come a little after the rest of it.
            if let index = banners.firstIndex(where: { $0.id == banner.id }) {
                // As it is now.
                banners[index].words = words
            } else {
                // New.
                banners.append(Banner(id: banner.id, words: words, cameAt: now))
            }
        }
        // The oldest that have left.
        let gone = Set(banners.map(\.id).filter { !onScreen.contains($0) }.dropLast(Self.limit))
        // Forgotten.
        banners.removeAll { gone.contains($0.id) }
        // Compared.
        match(at: now)
    }

    /// Notes that messages were read, whether they're shown or not.
    /// - Parameters:
    ///   - words: What they say, oldest first.
    ///   - now: The time.
    mutating func read(_ words: [String], at now: Date) {
        // Each.
        for text in words {
            // One more.
            count += 1
            // Kept for a moment.
            messages.append(Message(number: count, words: Self.number(of: text), readAt: now))
        }
        // Compared.
        match(at: now)
    }

    /// The banners on screen that have waited long enough for a message and have none.
    /// - Parameter now: The time.
    /// - Returns: The banners' IDs.
    func strangers(at now: Date) -> [String] {
        // Without a message, and there for a while.
        current.filter { $0.match == .none && Self.rest(of: $0, at: now) <= 0 }.map(\.id)
    }

    /// The banners that came a moment ago and may be for something that isn't a message.
    /// - Parameter now: The time.
    /// - Returns: The banners' IDs.
    func doubtful(at now: Date) -> [String] {
        // All but the ones with a message's words.
        current.filter { $0.match != .sure && now.timeIntervalSince($0.cameAt) < Self.time }.map(\.id)
    }

    /// How long until the next banner has waited long enough.
    /// - Parameter now: The time.
    /// - Returns: The seconds, or nil when none waits.
    func nextLook(after now: Date) -> TimeInterval? {
        // What each still has; the ones that are through have nothing.
        current.filter { $0.match == .none }.map { Self.rest(of: $0, at: now) }.filter { $0 > 0 }.min()
    }

    /// How long a banner still waits for a message, in seconds; 0 once it has waited long enough.
    /// - Parameters:
    ///   - banner: The banner.
    ///   - now: The time.
    private static func rest(of banner: Banner, at now: Date) -> TimeInterval {
        // What's left of its time.
        let rest = delay - now.timeIntervalSince(banner.cameAt)
        // Nearly nothing is nothing.
        return rest > tolerance ? rest : 0
    }

    /// The banners on screen, oldest first.
    private var current: [Banner] {
        // Without the ones that have left.
        banners.filter { onScreen.contains($0.id) }
    }

    /// Finds the message for each banner. One that has been there for longer keeps what was found.
    /// - Parameter now: The time.
    private mutating func match(at now: Date) {
        // Whether a message may still be for a banner.
        let isOpen: (Banner) -> Bool = { now.timeIntervalSince($0.cameAt) <= Self.time }
        // Those, also ones that have left already: their messages aren't for another one.
        let open = banners.indices.filter { isOpen(banners[$0]) }
        // Messages that none of those can be for are forgotten.
        messages.removeAll { now.timeIntervalSince($0.readAt) > 2 * Self.time }
        // The messages of the older ones.
        let taken = banners.filter { !isOpen($0) }.reduce(into: Set<Int>()) { $0.formUnion($1.messages) }
        // The ones that are nobody's so far.
        var others = messages.filter { !taken.contains($0.number) }
        // The words first.
        for index in open {
            // Shorthand.
            let banner = banners[index]
            // The messages that have them, too.
            let same = messages.filter { message in
                // The same words at about the same time; a picture without words is like any other.
                banner.words != nil && message.words == banner.words
                    && Self.isNear(banner, message, before: Self.time)
            }
            // Its own.
            banners[index].messages = Set(same.map(\.number))
            // Or none so far.
            banners[index].match = same.isEmpty ? .none : .sure
            // Nobody else's.
            others.removeAll { banners[index].messages.contains($0.number) }
        }
        // Then the rest, in the order they came.
        for index in open where banners[index].match == .none {
            // The first message that's left.
            guard let message = others.firstIndex(where: { Self.isNear(banners[index], $0, before: Self.delay) }) else {
                // None.
                continue
            }
            // It answers for this one only.
            banners[index].messages = [others.remove(at: message).number]
            // Without its words.
            banners[index].match = .likely
        }
    }

    /// A text as a number, which is the same for the same words while the app runs.
    /// - Parameter text: The text.
    /// - Returns: The number, or nil when it says nothing.
    private static func number(of text: String) -> Int? {
        // Without what's around it, as messages are read.
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing, or its hash.
        return words.isEmpty ? nil : words.hashValue
    }

    /// Whether a banner and a message came at about the same time.
    /// - Parameters:
    ///   - banner: The banner.
    ///   - message: The message.
    ///   - early: How long before the message the banner may have come, in seconds. After it, it has all of `time`.
    private static func isNear(_ banner: Banner, _ message: Message, before early: TimeInterval) -> Bool {
        // Later is more, earlier is less than nothing.
        (-early...time).contains(banner.cameAt.timeIntervalSince(message.readAt))
    }
}
