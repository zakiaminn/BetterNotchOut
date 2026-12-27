// CoreGraphics provides the pointer's place on any thread.
import CoreGraphics
// Foundation provides UUID.
import Foundation
// os provides the lock shared with other threads.
import os

/// What would be seen on an island right now: the level after a volume or brightness key, and a card.
///
/// A feature that keeps such a key from macOS has to know this while the key waits, on the event tap's thread, and one
/// that hides macOS's banner has to know it while the banner slides in, away from the main thread too. Neither the
/// islands nor AppKit can be asked there. So the display coordinator notes the answer here for every display each time
/// islands come, go, hide or show, and only the pointer is looked up when somebody asks. A key whose level nobody
/// would see belongs to macOS, which then changes the level and shows it itself. So does news whose card nobody would
/// see (`BannerHandover`).
public final class IslandReach: Sendable {
    /// One display, and what would be seen while the pointer is on it.
    public struct Display: Equatable, Sendable {
        /// Its area in global points with the origin at the top left of the main display, like an event's.
        public let frame: CGRect
        /// Whether an island would show the level.
        public let showsLevels: Bool
        /// The islands a card would be seen on; none when it would be seen nowhere.
        public let cardIslands: Set<DisplayID>

        /// Notes a display.
        /// - Parameters:
        ///   - frame: Its area, measured from the top left of the main display.
        ///   - showsLevels: Whether an island would show the level.
        ///   - cardIslands: The islands a card would be seen on.
        public init(frame: CGRect, showsLevels: Bool, cardIslands: Set<DisplayID>) {
            // Its area.
            self.frame = frame
            // The answer there.
            self.showsLevels = showsLevels
            // The other one.
            self.cardIslands = cardIslands
        }
    }

    /// Every display, main one first; none until the islands are up.
    private let displays = OSAllocatedUnfairLock<[Display]>(initialState: [])
    /// Where the pointer is, measured like the displays.
    private let pointer: @Sendable () -> CGPoint?
    /// Who hears when cards can be seen on other islands than before.
    @MainActor private var handlers: [UUID: @MainActor () -> Void] = [:]

    /// Creates a note without displays: nothing would be seen.
    /// - Parameter pointer: Where the pointer is; tests bring their own.
    public init(pointer: @escaping @Sendable () -> CGPoint? = { CGEvent(source: nil)?.location }) {
        // Kept.
        self.pointer = pointer
    }

    /// Replaces what is known about the displays, and tells who follows the cards.
    /// - Parameter displays: Every display, main one first.
    @MainActor public func update(_ displays: [Display]) {
        // Under the lock, for other threads.
        let before = self.displays.withLock { known in
            // What was known.
            defer { known = displays }
            // Handed back.
            return known
        }
        // Most updates change nothing about cards.
        guard before.map(\.cardIslands) != displays.map(\.cardIslands) else { return }
        // Everyone.
        for handler in Array(handlers.values) { handler() }
    }

    /// Runs `handler` each time cards can be seen on other islands than before.
    /// - Parameter handler: What to run.
    /// - Returns: The subscription; cancel it to stop.
    @MainActor public func onCardChange(perform handler: @escaping @MainActor () -> Void) -> ChangeSubscription {
        // Its name.
        let id = UUID()
        // Kept.
        handlers[id] = handler
        // Cancelling forgets exactly this one.
        return ChangeSubscription { [weak self] in self?.handlers[id] = nil }
    }

    /// Whether a level would be seen now. Any thread may ask, and the answer is quick.
    public var showsLevels: Bool {
        // The answer where the pointer is; without displays there's nothing to see.
        display(in: displays.withLock { $0 })?.showsLevels ?? false
    }

    /// Where cards can be seen now: `here` is where one would go that's shown at this moment, `anywhere` has every
    /// island that shows cards. Any thread may ask.
    public var cardIslands: (here: Set<DisplayID>, anywhere: Set<DisplayID>) {
        // Both from the same note.
        let displays = displays.withLock { $0 }
        // The pointer's display, and all of them together.
        return (display(in: displays)?.cardIslands ?? [], displays.reduce(into: []) { $0.formUnion($1.cardIslands) })
    }

    /// The display a popup would go by: the one under the pointer, or the main one.
    /// - Parameter displays: The displays as last noted.
    private func display(in displays: [Display]) -> Display? {
        // Where the pointer is.
        let point = pointer()
        // The display under it, which can also sit right on an edge; the main one when it's on none.
        return displays.first { area in point.map(area.frame.insetBy(dx: -0.5, dy: -0.5).contains) ?? false }
            ?? displays.first
    }
}
