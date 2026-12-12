import CoreGraphics
import Foundation
import Observation

/// Where the script is scrolled to, and how it moves: at a steady speed, by hand, or following a voice.
@MainActor
@Observable
final class TeleprompterEngine {
    /// How far the script is scrolled, in points.
    var offset: CGFloat = 0
    /// Whether it scrolls by itself.
    var isPlaying = false
    /// Points per second while playing.
    var speed: Double = 40
    /// The script's laid-out height, including the space above and below.
    var contentHeight: CGFloat = 0
    /// The strip's height.
    var viewportHeight: CGFloat = 0
    /// Each block's top and height in the laid-out script.
    var paragraphFrames: [Int: CGRect] = [:]
    /// Where following a voice is gliding to.
    private(set) var followTarget: CGFloat?
    /// The share of the strip above the reading line.
    static let readingLine: CGFloat = 0.3

    /// The furthest it can scroll: the last line at the reading line.
    var maxOffset: CGFloat {
        // Never negative.
        max(0, contentHeight - viewportHeight)
    }

    /// Whether anything is moving (so the clock should run).
    var isMoving: Bool {
        // Playing or gliding.
        isPlaying || followTarget != nil
    }

    /// Advances by a time step.
    /// - Parameter seconds: Time since the last step.
    func tick(_ seconds: Double) {
        // Gliding to the voice.
        if let target = followTarget {
            // A smooth approach: most of the way in a fifth of a second.
            let step = (target - offset) * CGFloat(min(1, seconds * 5))
            // Moved.
            offset = clamp(offset + step)
            // Close enough: arrived.
            if abs(target - offset) < 0.5 {
                // Exactly there.
                offset = clamp(target)
                // Done gliding.
                followTarget = nil
            }
        } else if isPlaying {
            // Steady scrolling.
            offset = clamp(offset + CGFloat(speed * seconds))
            // The end stops it.
            if offset >= maxOffset { isPlaying = false }
        }
    }

    /// Scrolls by hand (the wheel or trackpad).
    /// - Parameter points: Points down (negative goes back).
    func scroll(by points: CGFloat) {
        // A hand scroll wins over a glide.
        followTarget = nil
        // Moved.
        offset = clamp(offset + points)
    }

    /// Back to the top, paused.
    func restart() {
        // Stopped.
        isPlaying = false
        // No glide.
        followTarget = nil
        // The top.
        offset = 0
    }

    /// Glides so a word sits on the reading line.
    /// - Parameters:
    ///   - word: The word's index.
    ///   - script: The script.
    func follow(word: Int, in script: TeleprompterScript) {
        // Its block and that block's place.
        guard let paragraph = script.paragraph(containing: word), let frame = paragraphFrames[paragraph.id] else {
            return
        }
        // How far through the block the word is.
        let fraction = paragraph.wordCount > 1 ? CGFloat(word - paragraph.firstWord) / CGFloat(paragraph.wordCount) : 0
        // The word's height in the script.
        let y = frame.minY + fraction * frame.height
        // The offset that puts it on the reading line.
        followTarget = clamp(y - viewportHeight * Self.readingLine)
    }

    /// Keeps an offset within the script.
    /// - Parameter value: The offset.
    private func clamp(_ value: CGFloat) -> CGFloat {
        // Between the top and the end.
        min(maxOffset, max(0, value))
    }
}
