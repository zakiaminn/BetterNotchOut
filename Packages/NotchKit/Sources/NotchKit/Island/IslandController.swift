// Foundation provides TimeInterval and UUID.
import Foundation
// NotchUI provides the shared motion system.
import NotchUI
// OSLog provides signpost interval state.
import OSLog
// Observation provides the @Observable macro.
import Observation

/// Drives one display's island: its state, its popup slot and every open/close trigger
/// (CORE-04, CORE-05).
///
/// The rules live in `IslandStateMachine`; this class adds the timers (hover delay, exit delay,
/// idle timeout, popup duration) and the Esc/click-outside monitors, and runs every change through
/// the shared `MotionSystem`. Timers exist only while something is pending, so a closed island
/// holds none.
@MainActor
@Observable
public final class IslandController {
    /// Seconds after which a transition counts as settled even if SwiftUI never reports completion.
    public static let settleFallbackDelay: TimeInterval = 0.9

    /// The display this island lives on.
    public let displayID: DisplayID
    /// The base state.
    public private(set) var state: IslandState = .hidden
    /// The transient popup, if one is showing.
    public private(set) var popup: IslandPopup?
    /// Whether the pointer is over the island.
    public private(set) var isPointerInside = false
    /// The tab shown when open; nil picks the first available tab.
    public var selectedTabID: String?
    /// Sizes and corners for this display.
    public private(set) var layout: IslandLayout

    /// Called just before the presentation changes (the panel grows its window first).
    @ObservationIgnored public var onPresentationWillChange:
        ((_ from: IslandPresentation, _ to: IslandPresentation) -> Void)?
    /// Called once a change has settled (the panel shrinks its window to fit).
    @ObservationIgnored public var onPresentationDidSettle: ((IslandPresentation) -> Void)?

    /// Typed preferences (hover delay, exit delay, idle timeout…).
    @ObservationIgnored private let settings: SettingsStore
    /// The shared motion system.
    @ObservationIgnored private let motion: MotionSystem
    /// Runs delayed actions; injected for tests.
    @ObservationIgnored private let scheduler: any IslandScheduler
    /// Esc and click-outside monitors; injected for tests.
    @ObservationIgnored private let input: any IslandInputMonitoring
    /// Pending "open after the hover delay".
    @ObservationIgnored private var hoverWork: (any ScheduledWork)?
    /// Pending "close after the pointer left".
    @ObservationIgnored private var exitWork: (any ScheduledWork)?
    /// Pending "close after sitting idle".
    @ObservationIgnored private var idleWork: (any ScheduledWork)?
    /// Pending "remove the popup".
    @ObservationIgnored private var popupWork: (any ScheduledWork)?
    /// Pending fallback settle for the latest transition.
    @ObservationIgnored private var settleWork: (any ScheduledWork)?
    /// Set when the island was closed on purpose with the pointer on it, so it doesn't peek
    /// again until the pointer leaves.
    @ObservationIgnored private var hoverSuppressedUntilExit = false
    /// Whether the Esc and click-outside monitors are installed.
    @ObservationIgnored private var monitorsActive = false
    /// Increases with every transition, so stale completions are ignored.
    @ObservationIgnored private var generation = 0
    /// The Instruments interval for the transition in flight.
    @ObservationIgnored private var transitionSignpost: OSSignpostIntervalState?

    /// Creates a hidden island for one display.
    /// - Parameters:
    ///   - displayID: The display it lives on.
    ///   - layout: Its sizes and corners.
    ///   - settings: Typed preferences.
    ///   - motion: The shared motion system.
    ///   - scheduler: Runs delayed actions.
    ///   - input: Esc and click-outside monitors.
    public init(
        displayID: DisplayID,
        layout: IslandLayout,
        settings: SettingsStore,
        motion: MotionSystem,
        scheduler: any IslandScheduler,
        input: any IslandInputMonitoring
    ) {
        // Store the display.
        self.displayID = displayID
        // Store the layout.
        self.layout = layout
        // Store the settings.
        self.settings = settings
        // Store the motion system.
        self.motion = motion
        // Store the scheduler.
        self.scheduler = scheduler
        // Store the input monitor.
        self.input = input
    }

    /// What the island shows, combining the state and the popup slot.
    public var presentation: IslandPresentation {
        // Derive it from the two pieces of state.
        Self.presentation(state: state, popup: popup)
    }

    /// The presentation for a state and popup.
    /// - Parameters:
    ///   - state: The base state.
    ///   - popup: The popup slot.
    static func presentation(state: IslandState, popup: IslandPopup?) -> IslandPresentation {
        // The open panel always wins; a popup shows over closed or peek.
        switch state {
        // Off screen.
        case .hidden: .hidden
        // The panel.
        case .open: .open
        // Resting, unless a popup is up.
        case .closed: popup == nil ? .closed : .popup
        // Peeking, unless a popup is up.
        case .peek: popup == nil ? .peek : .popup
        }
    }

    /// Feeds an event to the island.
    /// - Parameter event: What happened.
    public func send(_ event: IslandEvent) {
        // Some events need bookkeeping before the transition table runs.
        switch event {
        case .pointerEntered:
            // Remember the pointer is on the island.
            isPointerInside = true
            // Coming back cancels a pending exit or idle close.
            cancelExitAndIdle()
            // After an intentional close, wait for the pointer to leave before peeking again.
            if hoverSuppressedUntilExit { return }
            // With hover-to-open off, a closed island ignores hovering.
            if state == .closed && !settings[CoreSettings.openOnHover] { return }
        case .pointerExited:
            // Remember the pointer left.
            isPointerInside = false
            // Leaving clears the suppression.
            hoverSuppressedUntilExit = false
            // An open island starts its exit and idle countdowns.
            if state == .open { scheduleExitAndIdle() }
        case .clickOutside:
            // Respect the "close when clicking elsewhere" switch.
            if !settings[CoreSettings.closeOnClickOutside] { return }
        default:
            // No bookkeeping for other events.
            break
        }
        // Ask the table what happens.
        guard let next = IslandStateMachine.next(from: state, on: event, pointerInside: isPointerInside) else { return }
        // Apply it.
        transition(to: next, because: event)
    }

    /// Reports where the pointer is; sends enter/exit only when it actually changed.
    /// - Parameter inside: Whether the pointer is over the island now.
    public func pointerMoved(inside: Bool) {
        // Ignore repeats.
        guard inside != isPointerInside else { return }
        // Translate into the matching event.
        send(inside ? .pointerEntered : .pointerExited)
    }

    /// Replaces the layout after the display changed.
    /// - Parameter layout: The new layout.
    public func updateLayout(_ layout: IslandLayout) {
        // Skip no-op updates.
        guard layout != self.layout else { return }
        // Store it; the view and panel follow.
        self.layout = layout
    }

    /// Shows a transient popup over the closed island, replacing any popup already up.
    /// - Parameter popup: What to show.
    public func showPopup(_ popup: IslandPopup) {
        // A hidden island shows nothing.
        guard state != .hidden else { return }
        // Cancel the previous popup's timer.
        popupWork?.cancel()
        // Animate it in.
        commit(state: state, popup: popup, motion: .popup)
        // Remove it after its duration.
        popupWork = scheduler.schedule(after: popup.duration) { [weak self] in
            // Only this popup; a newer one has its own timer.
            self?.dismissPopup(id: popup.id)
        }
    }

    /// Removes the popup.
    /// - Parameter id: Only remove this popup; nil removes whatever is up.
    public func dismissPopup(id: UUID? = nil) {
        // Nothing up, or a different popup is up.
        guard let popup, id == nil || popup.id == id else { return }
        // Cancel its timer.
        popupWork?.cancel()
        // Forget the timer.
        popupWork = nil
        // Animate it out.
        commit(state: state, popup: nil, motion: .popup)
    }

    /// Stops monitors and timers; call before dropping the controller.
    public func tearDown() {
        // Remove Esc and click-outside monitors.
        stopOpenMode()
        // Cancel the hover timer.
        hoverWork?.cancel()
        // Cancel the popup timer.
        popupWork?.cancel()
        // Cancel the fallback settle.
        settleWork?.cancel()
        // Drop callbacks so nothing calls back into a dead panel.
        onPresentationWillChange = nil
        // Drop the settle callback too.
        onPresentationDidSettle = nil
    }

    /// Moves to a new state, managing timers and monitors on the way.
    /// - Parameters:
    ///   - next: The new state.
    ///   - event: What caused it.
    private func transition(to next: IslandState, because event: IslandEvent) {
        // The state we're leaving.
        let previous = state
        // Leaving peek ends the hover countdown.
        if previous == .peek {
            // Cancel it.
            hoverWork?.cancel()
            // Forget it.
            hoverWork = nil
        }
        // Leaving open removes the monitors and countdowns.
        if previous == .open && next != .open {
            // Tear down open-only machinery.
            stopOpenMode()
        }
        // Closing on purpose under the pointer shouldn't bounce straight back into peek.
        if next == .closed && isPointerInside && [.escape, .toggle, .close, .clickOutside].contains(event) {
            // Wait for the pointer to leave first.
            hoverSuppressedUntilExit = true
        }
        // Pick the motion for this change.
        let kind: MotionKind = Self.motionKind(from: previous, to: next)
        // Log the change (no user data involved).
        Log.island.debug(
            "display \(self.displayID): \(previous.rawValue, privacy: .public) → \(next.rawValue, privacy: .public) (\(event.rawValue, privacy: .public))"
        )
        // Apply the state through the motion system.
        commit(state: next, popup: popup, motion: kind)
        // Entering peek starts the hover countdown.
        if next == .peek {
            // Count down to opening.
            startHoverDelay()
        }
        // Entering open installs the monitors.
        if next == .open && previous != .open {
            // Esc, click outside, idle.
            startOpenMode()
        }
    }

    /// Applies new state inside an animation and arranges for the settle callback.
    /// - Parameters:
    ///   - newState: The base state to apply.
    ///   - newPopup: The popup slot to apply.
    ///   - kind: Which spring to use.
    private func commit(state newState: IslandState, popup newPopup: IslandPopup?, motion kind: MotionKind) {
        // What's on screen now.
        let from = presentation
        // What will be on screen.
        let to = Self.presentation(state: newState, popup: newPopup)
        // Let the panel grow its window before the island grows.
        onPresentationWillChange?(from, to)
        // A new generation invalidates older settle callbacks.
        generation &+= 1
        // Capture it for the callbacks below.
        let current = generation
        // Close any interval still open from an interrupted transition.
        if let transitionSignpost {
            // End it.
            Log.signposter.endInterval("island transition", transitionSignpost)
        }
        // Start an Instruments interval for this transition.
        transitionSignpost = Log.signposter.beginInterval("island transition", "\(to.rawValue, privacy: .public)")
        // Animate the change.
        motion.perform(kind) {
            // The base state.
            state = newState
            // The popup slot.
            popup = newPopup
        } completion: { [weak self] in
            // SwiftUI says the animation is done.
            self?.settle(current)
        }
        // Replace any earlier fallback.
        settleWork?.cancel()
        // Settle anyway if SwiftUI never reports completion (e.g. the view isn't on screen).
        settleWork = scheduler.schedule(after: Self.settleFallbackDelay) { [weak self] in
            // Same settle path.
            self?.settle(current)
        }
    }

    /// Reports a settled presentation once per transition.
    /// - Parameter settledGeneration: The transition that finished.
    private func settle(_ settledGeneration: Int) {
        // A newer transition has started; it will settle on its own.
        guard settledGeneration == generation else { return }
        // Make sure the other path (completion or fallback) doesn't settle again.
        generation &+= 1
        // Cancel the fallback.
        settleWork?.cancel()
        // Forget it.
        settleWork = nil
        // Close the Instruments interval.
        if let transitionSignpost {
            // End it.
            Log.signposter.endInterval("island transition", transitionSignpost)
            // Forget it.
            self.transitionSignpost = nil
        }
        // Tell the panel.
        onPresentationDidSettle?(presentation)
    }

    /// Starts the countdown from peek to open.
    private func startHoverDelay() {
        // The configured delay, clamped to the allowed range.
        let delay = min(
            max(settings[CoreSettings.hoverOpenDelay], CoreSettings.hoverOpenDelayRange.lowerBound),
            CoreSettings.hoverOpenDelayRange.upperBound)
        // Zero delay opens right away.
        if delay <= 0 {
            // Skip the timer.
            send(.hoverDelayElapsed)
            // Done.
            return
        }
        // Wait, then open if still peeking.
        hoverWork = scheduler.schedule(after: delay) { [weak self] in
            // Feed the timer event.
            self?.send(.hoverDelayElapsed)
        }
    }

    /// Installs open-only machinery: Esc and click-outside monitors, and the idle countdown.
    private func startOpenMode() {
        // Install the monitors once.
        if !monitorsActive {
            // Start watching.
            input.start(
                onEscape: { [weak self] in
                    // Esc closes.
                    self?.send(.escape)
                },
                onClickOutside: { [weak self] in
                    // A click elsewhere closes.
                    self?.send(.clickOutside)
                })
            // Remember they're installed.
            monitorsActive = true
        }
        // Opened with the pointer elsewhere (shortcut, menu): only the idle timeout can close it.
        if !isPointerInside {
            // Start the idle countdown.
            scheduleIdle()
        }
    }

    /// Removes open-only machinery.
    private func stopOpenMode() {
        // Remove the monitors if installed.
        if monitorsActive {
            // Stop watching.
            input.stop()
            // Remember they're gone.
            monitorsActive = false
        }
        // Cancel the countdowns.
        cancelExitAndIdle()
    }

    /// Starts the exit countdown (if enabled) and the idle countdown after the pointer leaves.
    private func scheduleExitAndIdle() {
        // Replace older countdowns.
        cancelExitAndIdle()
        // Closing on pointer exit is a setting.
        if settings[CoreSettings.closeOnPointerExit] {
            // The configured delay, clamped.
            let delay = min(
                max(settings[CoreSettings.pointerExitCloseDelay], CoreSettings.pointerExitCloseDelayRange.lowerBound),
                CoreSettings.pointerExitCloseDelayRange.upperBound)
            // Close after it unless the pointer returns.
            exitWork = scheduler.schedule(after: delay) { [weak self] in
                // Feed the timer event.
                self?.send(.exitDelayElapsed)
            }
        }
        // The idle timeout is the backstop.
        scheduleIdle()
    }

    /// Starts the idle countdown if a timeout is set.
    private func scheduleIdle() {
        // Replace an older idle countdown.
        idleWork?.cancel()
        // The configured timeout; 0 means never.
        let timeout = settings[CoreSettings.idleCloseTimeout]
        // Never: no timer at all.
        guard timeout > 0 else {
            // Forget any old one.
            idleWork = nil
            // Done.
            return
        }
        // Close after the timeout unless something resets it.
        idleWork = scheduler.schedule(after: timeout) { [weak self] in
            // Feed the timer event.
            self?.send(.idleTimeoutElapsed)
        }
    }

    /// Cancels the exit and idle countdowns.
    private func cancelExitAndIdle() {
        // Cancel the exit countdown.
        exitWork?.cancel()
        // Forget it.
        exitWork = nil
        // Cancel the idle countdown.
        idleWork?.cancel()
        // Forget it.
        idleWork = nil
    }

    /// Which spring a state change uses.
    /// - Parameters:
    ///   - from: The old state.
    ///   - to: The new state.
    static func motionKind(from: IslandState, to: IslandState) -> MotionKind {
        // Pick by destination, then by origin.
        switch (from, to) {
        // Anything opening.
        case (_, .open): .open
        // Hover growth and hover cancel.
        case (_, .peek), (.peek, .closed): .peek
        // Everything else collapses.
        default: .close
        }
    }
}
