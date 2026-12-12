// CoreGraphics provides the seconds since the last input.
import CoreGraphics
// Foundation provides Date.
import Foundation
// IOKit provides the power assertions (a video keeping the display on).
import IOKit.pwr_mgt
// Observation provides the @Observable macro.
import Observation

/// Why counting is paused.
struct PauseReasons: OptionSet, Sendable {
    /// The raw bits.
    let rawValue: Int
    /// The screen is locked.
    static let locked = PauseReasons(rawValue: 1 << 0)
    /// The Mac or its displays sleep.
    static let asleep = PauseReasons(rawValue: 1 << 1)
    /// Nobody has touched the keyboard or mouse for a while.
    static let idle = PauseReasons(rawValue: 1 << 2)
}

/// Says how long since the last keyboard or mouse input, and whether a video holds the display on.
@MainActor
protocol PresenceSource {
    /// Seconds since the last input.
    var secondsSinceLastInput: TimeInterval { get }
    /// Whether another app keeps the display awake (a video playing), so idle still counts.
    var otherAppKeepsDisplayOn: Bool { get }
}

/// The system's answers.
struct SystemPresence: PresenceSource {
    /// Seconds since the last input of any kind.
    var secondsSinceLastInput: TimeInterval {
        // ~0 is "any event type".
        CGEventSource.secondsSinceLastEventType(
            .combinedSessionState, eventType: CGEventType(rawValue: ~0) ?? .null)
    }

    /// Whether a process other than this one holds a display-sleep assertion.
    var otherAppKeepsDisplayOn: Bool {
        // Assertions by process.
        var unmanaged: Unmanaged<CFDictionary>?
        // Ask IOKit.
        guard IOPMCopyAssertionsByProcess(&unmanaged) == kIOReturnSuccess,
            let byProcess = unmanaged?.takeRetainedValue() as? [NSNumber: [[String: Any]]]
        else { return false }
        // This process doesn't count (Keep Awake holds one too).
        let own = ProcessInfo.processInfo.processIdentifier
        // Any other process holding the display awake.
        return byProcess.contains { pid, assertions in
            // Not us, and one of its assertions keeps the display on.
            pid.int32Value != own
                && assertions.contains {
                    ($0[kIOPMAssertionTypeKey] as? String) == kIOPMAssertPreventUserIdleDisplaySleep
                }
        }
    }
}

/// Attributes time to the app in front, paused while locked, asleep or idle (TIME-11).
@MainActor
@Observable
final class ScreenTimeTracker {
    /// Seconds without input before counting pauses.
    var idleThreshold: TimeInterval = 120
    /// The longest span added at once; guards against missed sleep notices.
    static let longestSpan: TimeInterval = 600
    /// The shortest span that counts; flipping past an app on the way to another isn't use.
    static let shortestSpan: TimeInterval = 1

    /// Every recorded second.
    private(set) var ledger: UsageLedger
    /// The app in front and since when it's been counted, while counting.
    @ObservationIgnored private(set) var current: (app: String, since: Date)?
    /// The app in front, counted or not.
    @ObservationIgnored private(set) var frontApp: String?
    /// Why counting is paused (empty while counting).
    @ObservationIgnored private(set) var paused: PauseReasons = []
    /// Whether the ledger changed since the last save.
    @ObservationIgnored private(set) var hasUnsavedChanges = false
    /// The input and video checks.
    @ObservationIgnored private let presence: any PresenceSource

    /// Creates a tracker.
    /// - Parameters:
    ///   - ledger: The saved usage.
    ///   - presence: The input and video checks.
    init(ledger: UsageLedger = UsageLedger(), presence: any PresenceSource = SystemPresence()) {
        // The usage.
        self.ledger = ledger
        // The checks.
        self.presence = presence
    }

    /// An app came to the front.
    /// - Parameters:
    ///   - app: Its bundle ID (nil when unknown).
    ///   - now: When.
    func appActivated(_ app: String?, at now: Date) {
        // Close the previous app's span.
        commit(until: now)
        // Remember the new one.
        frontApp = app
        // Count it from now, unless paused.
        current = paused.isEmpty ? app.map { ($0, now) } : nil
    }

    /// Pauses counting for a reason.
    /// - Parameters:
    ///   - reason: Why.
    ///   - now: When the pause began.
    func pause(_ reason: PauseReasons, at now: Date) {
        // Close the running span at the pause.
        commit(until: now)
        // Nothing runs while paused.
        current = nil
        // Add the reason.
        paused.insert(reason)
    }

    /// Lifts one reason to pause; counting resumes when none is left.
    /// - Parameters:
    ///   - reason: The reason that ended.
    ///   - now: When it ended.
    func resume(_ reason: PauseReasons, at now: Date) {
        // Drop the reason.
        paused.remove(reason)
        // Still paused for another reason, or already counting: nothing more.
        guard paused.isEmpty, current == nil, let frontApp else { return }
        // Count the app in front from now.
        current = (frontApp, now)
    }

    /// Checks for idleness (called every minute) and records what's run so far.
    /// - Parameter now: The current time.
    func tick(at now: Date) {
        // Seconds since the last input.
        let idle = presence.secondsSinceLastInput
        // Idle long enough, with no video holding the display on.
        if idle >= idleThreshold && !presence.otherAppKeepsDisplayOn {
            // Pause from when the input stopped, not from now.
            if !paused.contains(.idle) { pause(.idle, at: now.addingTimeInterval(-idle)) }
        } else if paused.contains(.idle) {
            // Input came back (resume from when it did), or a video started (resume now).
            resume(.idle, at: idle < idleThreshold ? now.addingTimeInterval(-idle) : now)
        }
        // Record the running span so far, so a crash loses at most a minute.
        commit(until: now)
    }

    /// Records the running span up to a moment and restarts it there.
    /// - Parameter now: The moment.
    func commit(until now: Date) {
        // Only while counting.
        guard let current else { return }
        // Never more than the longest span (a missed sleep notice can't add hours).
        let start = max(current.since, now.addingTimeInterval(-Self.longestSpan))
        // Under a second (flipping past an app) isn't use: keep the span open.
        guard now.timeIntervalSince(start) >= Self.shortestSpan else { return }
        // Add it to the ledger.
        ledger.add(current.app, from: start, to: now)
        // Something to save.
        hasUnsavedChanges = true
        // The span continues from here.
        self.current = (current.app, now)
    }

    /// Notes that the ledger was saved.
    func markSaved() {
        // Nothing new since.
        hasUnsavedChanges = false
    }

    /// Forgets all usage.
    /// - Parameter now: The current time (the running span restarts here).
    func clear(at now: Date) {
        // Empty.
        ledger = UsageLedger()
        // Nothing to save; the file goes too.
        hasUnsavedChanges = false
        // Restart the running span now.
        if let current { self.current = (current.app, now) }
    }
}
