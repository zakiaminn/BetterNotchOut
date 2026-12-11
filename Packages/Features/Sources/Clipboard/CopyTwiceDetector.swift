// Foundation provides Date.
import Foundation

/// Spots "copy the same thing twice quickly", which opens clipboard history (CLIP-01).
///
/// Two ⌘C presses close together either land between two polls (the change count moves by two
/// at once) or in successive polls with the same content.
struct CopyTwiceDetector: Sendable {
    /// Longest gap between the two copies, in seconds.
    static let window: TimeInterval = 1.2

    /// The last copy's fingerprint and time.
    private var last: (hash: String, date: Date)?

    /// Creates a detector with no history.
    init() {}

    /// Records a copy and says whether it completes a copy-twice gesture.
    /// - Parameters:
    ///   - hash: The copy's content fingerprint.
    ///   - date: When it was seen.
    ///   - changeDelta: How far the change count moved since the previous check.
    mutating func record(hash: String, date: Date, changeDelta: Int) -> Bool {
        // The previous copy, if any.
        let previous = last
        // This copy becomes the previous one; a completed gesture starts over.
        last = (hash, date)
        // Two copies between polls: the delta alone can't prove they were the same content, but a
        // double press of ⌘C is by far the most common way to get one. (A few apps bump the count
        // twice per copy, which is why the gesture is off by default.)
        if changeDelta >= 2 {
            // Start over so a third press doesn't trigger again.
            last = nil
            // Gesture.
            return true
        }
        // Successive polls: same content within the window.
        if let previous, previous.hash == hash, date.timeIntervalSince(previous.date) <= Self.window {
            // Start over.
            last = nil
            // Gesture.
            return true
        }
        // Not (yet).
        return false
    }
}
