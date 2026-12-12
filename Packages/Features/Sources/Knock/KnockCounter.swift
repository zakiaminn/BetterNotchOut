// Foundation provides the times.
import Foundation

/// Where knocks come from.
enum KnockSource: String, CaseIterable, Sendable {
    /// Knuckles on the Mac itself.
    case chassis
    /// Several fingers on the trackpad.
    case trackpad
    /// A modifier key on its own.
    case modifier

    /// How long nothing may have been typed before the first knock. The chassis shakes with every
    /// key, so it needs the longest pause.
    var calm: TimeInterval {
        // By how easily typing looks like it.
        switch self {
        // Every key is a small knock.
        case .chassis: 0.7
        // Palms touch the trackpad while typing.
        case .trackpad: 0.4
        // Part of a shortcut.
        case .modifier: 0.25
        }
    }
}

/// Counts knocks that belong together (INP-09).
struct KnockCounter: Sendable {
    /// The longest pause between two knocks of a group.
    static let gap: TimeInterval = 0.45
    /// The pause after the last possible knock: macOS reports a key slightly after the chassis
    /// feels it, so even a certain count waits for that.
    static let settle: TimeInterval = 0.12
    /// The most knocks in a group.
    static let most = 3

    /// The group so far.
    private(set) var group: (source: KnockSource, count: Int, first: TimeInterval, last: TimeInterval)?

    /// Adds a knock.
    /// - Parameters:
    ///   - source: Where it came from.
    ///   - time: When.
    ///   - highest: The highest count that does something.
    /// - Returns: How long to wait for another before acting.
    mutating func add(_ source: KnockSource, at time: TimeInterval, highest: Int) -> TimeInterval {
        // The same group.
        if let group, group.source == source, time - group.last <= Self.gap {
            // One more.
            self.group = (source, group.count + 1, group.first, time)
        } else {
            // A new one.
            group = (source, 1, time, time)
        }
        // Nothing more to wait for.
        return (group?.count ?? 1) >= highest ? Self.settle : Self.gap
    }

    /// Ends the group.
    /// - Parameters:
    ///   - time: The time now.
    ///   - quiet: How long ago something was last typed or clicked.
    /// - Returns: Where the knocks came from and how many, or nil when they were typing or too many.
    mutating func finish(at time: TimeInterval, quiet: TimeInterval) -> (source: KnockSource, count: Int)? {
        // Over either way.
        defer { group = nil }
        // Up to three.
        guard let group, group.count <= Self.most else { return nil }
        // Nothing typed since a while before the first one.
        guard quiet > time - group.first + group.source.calm else { return nil }
        // Knocks.
        return (group.source, group.count)
    }
}
