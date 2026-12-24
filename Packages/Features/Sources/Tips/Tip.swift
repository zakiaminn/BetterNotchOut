// Foundation provides dates.
import Foundation

/// One thing the app can do that the user may not know about.
struct Tip: Identifiable, Equatable, Sendable {
    /// A stable name, remembered once the tip was shown. Never rename one.
    let id: String
    /// The symbol beside the text.
    let systemImage: String
    /// The tool or the trick.
    let title: String
    /// What it's good for, in a sentence.
    let detail: String
    /// Where the settings show it: a page, or a page and a row.
    let place: String
    /// The feature it's about: once that's on, the tip is pointless. nil for tips about the island itself.
    var feature: String?
    /// The apps in which it's useful, by bundle ID; empty when it's useful anywhere.
    var apps: Set<String> = []
    /// How many displays it takes to be useful.
    var displays = 1

    /// A tip about a feature that's off by default.
    /// - Parameters:
    ///   - feature: Its ID.
    ///   - systemImage: The symbol.
    ///   - title: The feature's name.
    ///   - detail: What it's good for.
    ///   - apps: The apps in which it's useful.
    ///   - displays: How many displays it takes.
    static func feature(
        _ feature: String, systemImage: String, title: String, detail: String, apps: Set<String> = [],
        displays: Int = 1
    ) -> Tip {
        // The switch at the top of its page.
        Tip(
            id: feature, systemImage: systemImage, title: title, detail: detail, place: "feature.\(feature)#enabled",
            feature: feature, apps: apps, displays: displays)
    }
}

/// What's known when a tip might be shown.
struct TipFacts {
    /// The app in front.
    var app: String?
    /// How many displays there are.
    var displays = 1
    /// The tips that were shown before.
    var seen: Set<String> = []
    /// When the last one was shown.
    var last: Date?
    /// The time.
    var now = Date()
    /// Whether a feature is on.
    var isOn: (String) -> Bool = { _ in false }
}

/// Chooses a tip by what the user is doing (CORE-14). Knows nothing about windows or clocks, so it can be tested.
enum TipEngine {
    /// The shortest time between two tips, so one late at night isn't followed by one in the morning.
    static let pause: TimeInterval = 12 * 3600
    /// How long it's quiet before a tip comes that has nothing to do with the app in front.
    static let generalPause: TimeInterval = 3 * 86_400

    /// Whether a tip may be shown at all: at most one a day.
    /// - Parameters:
    ///   - last: When the last one was shown.
    ///   - now: The time.
    ///   - calendar: Knows when a day begins.
    static func isDue(last: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        // The first one ever.
        guard let last else { return true }
        // A clock that was set back must not stop tips for good.
        guard last <= now else { return true }
        // Another day, and not right after midnight.
        return !calendar.isDate(last, inSameDayAs: now) && now.timeIntervalSince(last) >= pause
    }

    /// The tip to show now.
    /// - Parameters:
    ///   - tips: All of them, the most useful first.
    ///   - facts: What's known.
    ///   - calendar: Knows when a day begins.
    /// - Returns: nil when there's nothing useful to say.
    static func next(from tips: [Tip], facts: TipFacts, calendar: Calendar = .current) -> Tip? {
        // One a day.
        guard isDue(last: facts.last, now: facts.now, calendar: calendar) else { return nil }
        // New to the user, about something that's off, and possible on this Mac.
        let useful = tips.filter { tip in
            // Each condition.
            !facts.seen.contains(tip.id) && !(tip.feature.map(facts.isOn) ?? false) && facts.displays >= tip.displays
        }
        // About what they're doing right now.
        if let app = facts.app, let fitting = useful.first(where: { $0.apps.contains(app) }) { return fitting }
        // Something general has to wait longer.
        if let last = facts.last, last <= facts.now, facts.now.timeIntervalSince(last) < generalPause { return nil }
        // The first that fits anywhere.
        return useful.first { $0.apps.isEmpty }
    }
}
