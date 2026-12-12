// Foundation provides Date and Calendar.
import Foundation
// NotchKit provides the deadline alarm and settings keys.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// Keep Awake's settings (TIME-07). Keys start with `keepAwake.`.
enum KeepAwakeSettings {
    /// Keep the display on too, not only the system.
    static let displayOn = SettingKey<Bool>("keepAwake.displayOn", default: true)
    /// What a click turns on, in minutes; 0 means until turned off.
    static let defaultMinutes = SettingKey<Int>("keepAwake.defaultMinutes", default: 0)
    /// Hours between "still on" reminders while it stays on; 0 for none.
    static let reminderHours = SettingKey<Int>("keepAwake.reminderHours", default: 2)
    /// A toggle in the menu bar.
    static let menuBarItem = SettingKey<Bool>("keepAwake.menuBarItem", default: false)
    /// A cup beside the notch while it's on.
    static let showsStatus = SettingKey<Bool>("keepAwake.showsStatus", default: true)
}

/// How long Keep Awake stays on.
enum AwakeSpan: Equatable, Sendable {
    /// Until turned off.
    case indefinitely
    /// For a length of time.
    case duration(Duration)
    /// Until a wall-clock time.
    case until(Date)

    /// The lengths offered in menus, in minutes.
    static let menuMinutes = [15, 30, 60, 120, 240, 480]

    /// The next whole hours after a date, for the "Until" menu.
    /// - Parameters:
    ///   - date: Now.
    ///   - count: How many hours to list.
    ///   - calendar: The user's calendar.
    static func nextWholeHours(after date: Date, count: Int, calendar: Calendar = .current) -> [Date] {
        // The start of the current hour.
        let hour = calendar.dateInterval(of: .hour, for: date)?.start ?? date
        // The next `count` hours after it.
        return (1...max(1, count)).compactMap { calendar.date(byAdding: .hour, value: $0, to: hour) }
    }
}

/// Keeps the Mac awake for a while (TIME-07): one IOPMAssertion while on, released when turned
/// off, when its time ends and when the feature stops (including on quit).
@MainActor
@Observable
final class KeepAwakeController {
    /// What holds the Mac awake.
    @ObservationIgnored private let holder: any AwakeHolding
    /// The assertion, while on.
    @ObservationIgnored private var hold: (any AwakeHold)?
    /// Turns it off when its time ends.
    @ObservationIgnored private let endAlarm = DeadlineAlarm()
    /// Fires the "still on" reminder.
    @ObservationIgnored private let reminderAlarm = DeadlineAlarm()
    /// Runs when the reminder is due; set by the feature.
    @ObservationIgnored var onReminder: (@MainActor () -> Void)?
    /// Runs after it turns on or off; set by the feature.
    @ObservationIgnored var onChange: (@MainActor () -> Void)?

    /// Whether it's on.
    private(set) var isOn = false
    /// When it turns off by itself, as a wall-clock date (for display), or nil.
    private(set) var endsAt: Date?
    /// Whether the display is kept on too (applies from the next time it turns on).
    var displayOn = true
    /// Hours between reminders; 0 for none.
    var reminderHours = 2

    /// Creates the controller.
    /// - Parameter holder: What makes assertions (tests pass a counter).
    init(holder: any AwakeHolding = IOKitAwakeHolder()) {
        // Keep the holder.
        self.holder = holder
    }

    /// Whether an assertion is held right now (for tests).
    var isHolding: Bool {
        // Held means not released.
        hold != nil
    }

    /// Turns it on for a span, replacing any earlier span.
    /// - Parameters:
    ///   - span: How long.
    ///   - now: The wall clock's now.
    func turnOn(_ span: AwakeSpan, now: Date = Date()) {
        // A fresh assertion every time, so a changed display choice applies.
        releaseHold()
        // Ask macOS to stay awake.
        hold = holder.hold(displayOn: displayOn, reason: "BetterNotchOut Keep Awake")
        // Refused: stay off.
        guard hold != nil else {
            // Nothing held.
            turnOff()
            // Done.
            return
        }
        // On.
        isOn = true
        // The wall-clock end, if any.
        let end: Date?
        // Each span ends differently.
        switch span {
        case .indefinitely:
            // No end.
            end = nil
        case .duration(let length):
            // Now plus the length.
            end = now.addingTimeInterval(length.timeInterval)
        case .until(let date):
            // That time.
            end = date
        }
        // Remember it for display.
        endsAt = end
        // Arm the end on the continuous clock.
        if let end {
            // Seconds until the end (at least a moment).
            let seconds = max(0.001, end.timeIntervalSince(now))
            // Turn off then.
            endAlarm.arm(at: .now + .milliseconds(Int64(seconds * 1000))) { [weak self] in
                // Time's up.
                self?.turnOff()
            }
        } else {
            // No end to wait for.
            endAlarm.cancel()
        }
        // Remind later if it stays on that long.
        armReminder()
        // Tell the feature.
        onChange?()
    }

    /// Turns it off and releases the assertion.
    func turnOff() {
        // Let the Mac sleep.
        releaseHold()
        // No end to wait for.
        endAlarm.cancel()
        // No reminder.
        reminderAlarm.cancel()
        // Already off: stay quiet.
        guard isOn else { return }
        // Off.
        isOn = false
        // No end.
        endsAt = nil
        // Tell the feature.
        onChange?()
    }

    /// Turns it off, or on for a span.
    /// - Parameter span: How long to stay on when turning on.
    func toggle(_ span: AwakeSpan) {
        // Off when on, on when off.
        if isOn { turnOff() } else { turnOn(span) }
    }

    /// Schedules the next "still on" reminder.
    private func armReminder() {
        // No reminders wanted.
        guard reminderHours > 0, isOn else {
            // Nothing to wait for.
            reminderAlarm.cancel()
            // Done.
            return
        }
        // The interval.
        let interval: Duration = .seconds(reminderHours * 3600)
        // Not worth reminding when it ends before the reminder would.
        if let endsAt, endsAt.timeIntervalSinceNow <= interval.timeInterval {
            // Nothing to wait for.
            reminderAlarm.cancel()
            // Done.
            return
        }
        // Remind after the interval, then again.
        reminderAlarm.arm(at: .now + interval) { [weak self] in
            // Tell the user.
            self?.onReminder?()
            // And schedule the next.
            self?.armReminder()
        }
    }

    /// Releases the assertion, if any.
    private func releaseHold() {
        // Release it.
        hold?.release()
        // Forget it.
        hold = nil
    }
}
