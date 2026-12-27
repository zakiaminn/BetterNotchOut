// CoreGraphics provides the pointer's place on any thread.
import CoreGraphics
// os provides the lock shared with the event tap's thread.
import os

/// Whether the level after a volume or brightness key would be seen on an island right now.
///
/// A feature that keeps such a key from macOS has to know this while the key waits, on the event tap's thread, where
/// neither the islands nor AppKit can be asked. So the display coordinator notes the answer here for every display
/// each time islands come, go, hide or show, and only the pointer is looked up when the key comes. A key whose level
/// nobody would see belongs to macOS, which then changes the level and shows it itself.
public final class IslandReach: Sendable {
    /// One display, and what a key pressed while the pointer is on it would do.
    public struct Display: Equatable, Sendable {
        /// Its area in global points with the origin at the top left of the main display, like an event's.
        public let frame: CGRect
        /// Whether an island would show the level.
        public let showsLevels: Bool

        /// Notes a display.
        /// - Parameters:
        ///   - frame: Its area, measured from the top left of the main display.
        ///   - showsLevels: Whether an island would show the level.
        public init(frame: CGRect, showsLevels: Bool) {
            // Its area.
            self.frame = frame
            // The answer there.
            self.showsLevels = showsLevels
        }
    }

    /// Every display, main one first; none until the islands are up.
    private let displays = OSAllocatedUnfairLock<[Display]>(initialState: [])
    /// Where the pointer is, measured like the displays.
    private let pointer: @Sendable () -> CGPoint?

    /// Creates a note without displays: nothing would be seen.
    /// - Parameter pointer: Where the pointer is; tests bring their own.
    public init(pointer: @escaping @Sendable () -> CGPoint? = { CGEvent(source: nil)?.location }) {
        // Kept.
        self.pointer = pointer
    }

    /// Replaces what is known about the displays.
    /// - Parameter displays: Every display, main one first.
    public func update(_ displays: [Display]) {
        // Under the lock, for the tap's thread.
        self.displays.withLock { $0 = displays }
    }

    /// Whether a level would be seen now. Any thread may ask, and the answer is quick.
    public var showsLevels: Bool {
        // The displays as last noted.
        let displays = displays.withLock { $0 }
        // Where the popup would go.
        let point = pointer()
        // The display under the pointer, which can also sit right on an edge.
        let display = displays.first { area in point.map(area.frame.insetBy(dx: -0.5, dy: -0.5).contains) ?? false }
        // Its answer, or the main display's when the pointer is on none; without displays there's nothing to see.
        return (display ?? displays.first)?.showsLevels ?? false
    }
}
