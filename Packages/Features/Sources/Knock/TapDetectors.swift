// CoreGraphics provides modifier flags.
import CoreGraphics
// Foundation provides the times.
import Foundation
// NotchKit provides tap events.
import NotchKit
// SystemBridge provides touches.
import SystemBridge

/// Finds taps with several fingers in the trackpad's frames (INP-09).
struct TrackpadTapDetector: Sendable {
    /// The longest touch that's still a tap.
    static let length: TimeInterval = 0.3
    /// How far a finger may slide, as a part of the trackpad.
    static let slide: Float = 0.05

    /// How many fingers.
    var fingers: Int

    /// When the first finger came down; nil while none is.
    private var start: TimeInterval?
    /// Where each finger came down.
    private var origins: [Int32: TouchPoint] = [:]
    /// Whether it's already more than a tap.
    private var isSpoiled = false

    /// Creates a detector.
    /// - Parameter fingers: How many fingers.
    init(fingers: Int) {
        // Kept.
        self.fingers = fingers
    }

    /// Takes a frame.
    /// - Parameters:
    ///   - touches: The fingers down.
    ///   - time: When.
    /// - Returns: Whether a tap with the right number of fingers just ended.
    mutating func feed(_ touches: [TouchPoint], at time: TimeInterval) -> Bool {
        // All lifted.
        if touches.isEmpty {
            // Starts over either way.
            defer {
                // No touch.
                start = nil
                // No fingers.
                origins = [:]
                // Clean.
                isSpoiled = false
            }
            // Short, still, and with exactly as many fingers.
            guard let start, !isSpoiled else { return false }
            // A tap.
            return origins.count == fingers && time - start <= Self.length
        }
        // The first finger.
        if start == nil { start = time }
        // Each one.
        for touch in touches {
            // New.
            guard let origin = origins[touch.id] else {
                // Remembered.
                origins[touch.id] = touch
                // The next.
                continue
            }
            // Sliding is scrolling or swiping.
            if max(abs(touch.x - origin.x), abs(touch.y - origin.y)) > Self.slide { isSpoiled = true }
        }
        // Not over.
        return false
    }
}

/// A modifier key that can be tapped.
enum KnockKey: String, CaseIterable, Sendable {
    /// Left ⌃.
    case leftControl
    /// Left ⌥.
    case leftOption
    /// Left ⌘.
    case leftCommand
    /// Right ⌘.
    case rightCommand
    /// Right ⌥.
    case rightOption
    /// fn, or the globe key.
    case function

    /// Its key code.
    var keyCode: Int64 {
        // Told apart by side.
        switch self {
        // ⌃.
        case .leftControl: 59
        // ⌥.
        case .leftOption: 58
        // ⌘.
        case .leftCommand: 55
        // ⌘ on the right.
        case .rightCommand: 54
        // ⌥ on the right.
        case .rightOption: 61
        // fn.
        case .function: 63
        }
    }

    /// The flag events carry while it's held.
    var flag: CGEventFlags {
        // The same for both sides.
        switch self {
        // ⌃.
        case .leftControl: .maskControl
        // ⌥.
        case .leftOption, .rightOption: .maskAlternate
        // ⌘.
        case .leftCommand, .rightCommand: .maskCommand
        // fn.
        case .function: .maskSecondaryFn
        }
    }
}

/// Finds taps of a modifier key on its own (INP-09).
struct ModifierTapDetector: Sendable {
    /// The longest press that's still a tap.
    static let length: TimeInterval = 0.3
    /// Every modifier a press may be combined with.
    static let modifiers: CGEventFlags = [
        .maskControl, .maskAlternate, .maskShift, .maskCommand, .maskSecondaryFn,
    ]

    /// Which key.
    var key: KnockKey
    /// When it went down on its own; nil otherwise.
    private var start: TimeInterval?

    /// Creates a detector.
    /// - Parameter key: Which key.
    init(key: KnockKey) {
        // Kept.
        self.key = key
    }

    /// Takes a key or click event.
    /// - Parameters:
    ///   - event: The event.
    ///   - time: When.
    /// - Returns: Whether a tap just ended.
    mutating func feed(_ event: TapEvent, at time: TimeInterval) -> Bool {
        // Anything else while it's down means it's being used as a modifier.
        guard event.type == .flagsChanged, event.keyCode == key.keyCode else {
            // Not a tap any more.
            start = nil
            // Nothing.
            return false
        }
        // What's held now.
        let held = event.flags.intersection(Self.modifiers)
        // Down, with nothing else held.
        if held.contains(key.flag) {
            // Only alone.
            start = held == key.flag ? time : nil
            // Not over.
            return false
        }
        // Starts over.
        defer { start = nil }
        // Up again, quickly, and with nothing else held.
        guard let start, held.isEmpty else { return false }
        // A tap.
        return time - start <= Self.length
    }
}
