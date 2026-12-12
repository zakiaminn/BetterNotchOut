// AppKit provides NSScreen, for the screen's physical size.
import AppKit
// Foundation provides Date.
import Foundation
// NotchKit provides Duration.timeInterval.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// Today's activity, the history and the level (TIME-10). The tap thread only counts; this model
/// drains the counts when a view shows them, every few minutes for saving, and on stop.
@MainActor
@Observable
final class ActivityModel {
    /// Every day so far, plus all-time totals.
    private(set) var history: ActivityHistory
    /// The goals that fill the rings.
    var goals = ActivityGoals()

    /// Counts events on the tap's thread.
    @ObservationIgnored let counter = ActivityCounter()
    /// Whether the history changed since it was last saved.
    @ObservationIgnored private(set) var hasUnsavedChanges = false
    /// Millimeters of screen per point of pointer travel.
    @ObservationIgnored var millimetersPerPoint: Double
    /// Since when focus time hasn't been recorded yet, while a focus session runs.
    @ObservationIgnored private var focusMark: ContinuousClock.Instant?
    /// The wall clock (tests pass their own).
    @ObservationIgnored private let date: @MainActor () -> Date
    /// The monotonic clock (tests pass their own).
    @ObservationIgnored private let instant: @MainActor () -> ContinuousClock.Instant

    /// Creates the model.
    /// - Parameters:
    ///   - history: The saved history.
    ///   - millimetersPerPoint: Screen millimeters per point.
    ///   - date: The wall clock.
    ///   - instant: The monotonic clock.
    init(
        history: ActivityHistory = ActivityHistory(), millimetersPerPoint: Double = 0.25,
        date: @escaping @MainActor () -> Date = { Date() },
        instant: @escaping @MainActor () -> ContinuousClock.Instant = { .now }
    ) {
        // The history.
        self.history = history
        // The scale.
        self.millimetersPerPoint = millimetersPerPoint
        // The clocks.
        self.date = date
        // Monotonic.
        self.instant = instant
    }

    /// Today's activity (call `refresh()` first for the latest).
    var today: ActivityDay {
        // From the history.
        history.day(date())
    }

    /// All-time experience points.
    var experience: Double {
        // From the totals.
        history.total.experience
    }

    /// The current level.
    var level: Int {
        // From experience.
        ActivityLevel.level(for: experience)
    }

    /// How far through the current level, 0 to 1.
    var levelProgress: Double {
        // From experience.
        ActivityLevel.progress(for: experience)
    }

    /// Moves what was counted (and focus time so far) into today.
    func refresh() {
        // Counts from the tap.
        let counts = counter.drain()
        // Focus minutes since the mark.
        var focusMinutes = 0.0
        // Only while focusing.
        if let focusMark {
            // Now.
            let now = instant()
            // Minutes since the mark.
            focusMinutes = (now - focusMark).timeInterval / 60
            // Move the mark.
            self.focusMark = now
        }
        // Nothing new: leave the history alone (no needless observation updates).
        guard !counts.isEmpty || focusMinutes > 0 else { return }
        // Record it today.
        history.record(
            ActivityDay(
                keystrokes: counts.keystrokes, clicks: counts.clicks,
                meters: counts.pointerPoints * millimetersPerPoint / 1000, focusMinutes: focusMinutes),
            on: date())
        // Something to save.
        hasUnsavedChanges = true
    }

    /// Notes that the history was just saved.
    func markSaved() {
        // Nothing new since.
        hasUnsavedChanges = false
    }

    /// Starts or stops counting focus time.
    /// - Parameter focusing: Whether a focus session runs now.
    func focusChanged(_ focusing: Bool) {
        // Record what's pending first (it ends any running focus span).
        refresh()
        // Start a span, or end it.
        focusMark = focusing ? instant() : nil
    }

    /// Forgets all activity.
    func reset() {
        // Drop anything pending.
        _ = counter.drain()
        // Empty history.
        history = ActivityHistory()
        // Nothing to save (the file is deleted along with it).
        hasUnsavedChanges = false
        // A running focus span starts over now.
        if focusMark != nil { focusMark = instant() }
    }

    /// Millimeters per point on the main screen, from its physical size; 0.25 when unknown.
    static func screenMillimetersPerPoint() -> Double {
        // The main screen and its display ID.
        guard let screen = NSScreen.main,
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { return 0.25 }
        // Its size in millimeters.
        let size = CGDisplayScreenSize(CGDirectDisplayID(number.uint32Value))
        // Unknown sizes (some projectors) fall back.
        guard size.width > 0, screen.frame.width > 0 else { return 0.25 }
        // Millimeters per point.
        return size.width / screen.frame.width
    }
}
