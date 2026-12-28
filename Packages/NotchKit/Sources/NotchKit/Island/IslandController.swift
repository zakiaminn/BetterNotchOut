// AppKit tells which way the language is read.
import AppKit
// CoreGraphics provides CGRect and CGSize.
import CoreGraphics
// Foundation provides TimeInterval and UUID.
import Foundation
// NotchUI provides the shared motion system.
import NotchUI
// OSLog provides signpost interval state.
import OSLog
// Observation provides the @Observable macro.
import Observation

/// Why an island is off screen even though its display shows the island.
public enum IslandHideReason: String, Sendable, CaseIterable {
    /// The user pressed the hide shortcut or button (BEH-06).
    case userHidden
    /// A full-screen app is in front on this display (BEH-03).
    case fullScreen
    /// An app the user chose is in front (BEH-04).
    case hiddenApp
    /// The front app's menus reach the island (BEH-02).
    case menusOverlap
    /// The display is mirrored (BEH-05).
    case mirroring
    /// A screen capture is running and capture privacy says hide everywhere (BEH-05).
    case capture
    /// One feature runs alone, without the island (FACE-03).
    case onlyFeature
}

/// A two-finger swipe over the island (BEH-07).
public enum IslandSwipe: String, Sendable {
    /// Fingers moved up.
    case up
    /// Fingers moved down.
    case down
    /// Fingers moved left.
    case left
    /// Fingers moved right.
    case right
}

/// Drives one display's island: its state, its popup slot and every open/close trigger
/// (CORE-04, CORE-05), plus pinning (BEH-08), hiding (BEH-*), tab choice (CORE-06, CORE-07) and
/// layout changes.
///
/// The rules live in `IslandStateMachine`; this class adds the timers (hover delay, exit delay,
/// idle timeout, popup duration) and the Esc/click-outside/tab-key monitors, and runs every change
/// through the shared `MotionSystem`. Timers exist only while something is pending, so a closed
/// island holds none.
@MainActor
@Observable
public final class IslandController {
    /// Seconds after which a transition counts as settled even if the pose never lands (its
    /// window gets no frames while off screen). Longer than the slowest spring: gentle at half speed.
    public static let settleFallbackDelay: TimeInterval = 2.5

    /// The display this island lives on.
    public let displayID: DisplayID
    /// The base state.
    public private(set) var state: IslandState = .hidden
    /// The transient popup, if one is showing.
    public private(set) var popup: IslandPopup?
    /// Whether the pointer is over the island.
    public private(set) var isPointerInside = false
    /// The tab shown when open; nil picks the first available tab.
    public private(set) var selectedTabID: String?
    /// Sizes and corners for this display.
    public private(set) var layout: IslandLayout
    /// Whether the panel is pinned open (BEH-08).
    public private(set) var isPinned = false
    /// Why the island is hidden right now; empty when it may show.
    public private(set) var hideReasons: Set<IslandHideReason> = []
    /// Whether the island is on the lock screen, where anybody may be in front of it (LOCK-01). It then
    /// stays closed and takes no input, and only popups made for a locked screen appear.
    public private(set) var isLocked = false
    /// A size being dragged out with the panel corner, before it's saved (CORE-07).
    public private(set) var resizeOverride: CGSize?
    /// The island's outline, content fades and visibility, moved frame by frame toward the
    /// presentation's own pose.
    public let pose: FrameAnimator<IslandPose>
    /// The popup on screen, kept while it fades out after the slot empties.
    public private(set) var shownPopup: IslandPopup?

    /// Called just before the window must grow: the union of the old and new island frames, and
    /// whether anything will be visible.
    @ObservationIgnored public var onFrameWillChange: ((_ frame: CGRect, _ willBeVisible: Bool) -> Void)?
    /// Called once a change has settled with the island's final frame, or nil when it's hidden.
    @ObservationIgnored public var onFrameDidSettle: ((_ frame: CGRect?) -> Void)?
    /// Called when something the layout depends on changed (selected tab, a corner drag); the
    /// owner recomputes the layout and hands it back through `applyLayout`.
    @ObservationIgnored public var onNeedsLayout: ((_ animated: Bool) -> Void)?
    /// What ⌘K does while open, asked each time the island opens; nil leaves ⌘K to the front app.
    @ObservationIgnored public var onPaletteKey: (() -> (@MainActor () -> Void)?)?
    /// Whether every key belongs to a tab while it has the keyboard; asked with the tab's ID.
    @ObservationIgnored public var tabTakesAllKeys: ((String) -> Bool)?
    /// Picks the tab to open on (CORE-06); nil keeps the current one.
    @ObservationIgnored public var tabOnOpen: (() -> String?)?
    /// The tab IDs keyboard and swipe navigation steps through, in order (CORE-07).
    @ObservationIgnored public var navigableTabIDs: (() -> [String])?
    /// Called when the user picks a tab, to remember it as the last used one.
    @ObservationIgnored public var onTabSelected: ((String) -> Void)?
    /// Called for horizontal swipes over the closed island (changing tracks, from M2 on).
    @ObservationIgnored public var onClosedSwipe: ((IslandSwipe) -> Void)?
    /// Whether a peek shows an activity's hover view and stays a peek instead of opening after the
    /// hover delay (CORE-09, MUS-02); a click still opens. Nil means never.
    @ObservationIgnored public var holdsPeek: (() -> Bool)?
    /// Whether the closed island shows an activity with buttons of its own (a call), which then take
    /// the clicks. Nil means never.
    @ObservationIgnored public var closedTakesClicks: (() -> Bool)?

    /// Typed preferences (hover delay, exit delay, idle timeout…).
    @ObservationIgnored private let settings: SettingsStore
    /// The shared motion system.
    @ObservationIgnored private let motion: MotionSystem
    /// Runs delayed actions; injected for tests.
    @ObservationIgnored private let scheduler: any IslandScheduler
    /// Esc, click-outside and tab-key monitors; injected for tests.
    @ObservationIgnored private let input: any IslandInputMonitoring
    /// Pending "open after the hover delay".
    @ObservationIgnored private var hoverWork: (any ScheduledWork)?
    /// Pending "close after the pointer left".
    @ObservationIgnored private var exitWork: (any ScheduledWork)?
    /// Pending "close after sitting idle".
    @ObservationIgnored private var idleWork: (any ScheduledWork)?
    /// Pending "remove the popup".
    @ObservationIgnored private var popupWork: (any ScheduledWork)?
    /// Whether a text field on the popup card has the keyboard; the card stays up meanwhile.
    public private(set) var isTypingInCard = false
    /// A card a plain popup (a volume key) is covering for a moment. Only while that one is up.
    @ObservationIgnored private var coveredCard: IslandPopup?
    /// Whether that card was in use when it was covered: somebody was reading it, or it was behind the open panel. The
    /// plain popup is smaller, so the pointer may be beside it now without having moved.
    @ObservationIgnored private var coveredCardWasHeld = false
    /// Cards that can't be shown yet: another is being read or typed in, the Mac is locked, or it isn't their turn
    /// (`IslandPopup.waitsItsTurn`). In the order they come up.
    @ObservationIgnored private var waitingCards: [IslandPopup] = []
    /// The most cards that wait; older ones are dropped, since their feature keeps a list anyway.
    static let waitingCardLimit = 5
    /// Pending fallback settle for the latest transition.
    @ObservationIgnored private var settleWork: (any ScheduledWork)?
    /// Set when the island was closed on purpose with the pointer on it, so it doesn't peek
    /// again until the pointer leaves.
    @ObservationIgnored private var hoverSuppressedUntilExit = false
    /// Whether the input monitors are installed.
    @ObservationIgnored private var monitorsActive = false
    /// Whether the island was opened on purpose, for watching the keys again.
    @ObservationIgnored private var openedIntentionally = false
    /// Whether the island has the keyboard.
    @ObservationIgnored private var hasKeyboard = false
    /// Whether the selected tab has every key now.
    @ObservationIgnored private var tabHasAllKeys = false
    /// Increases with every transition, so stale completions are ignored.
    @ObservationIgnored private var generation = 0
    /// The Instruments interval for the transition in flight.
    @ObservationIgnored private var transitionSignpost: OSSignpostIntervalState?
    /// True while a hidden island is shown on request (the shortcut) until it closes again.
    @ObservationIgnored private var isRevealed = false
    /// The tab a request asked to open on, used instead of `tabOnOpen` for that one opening.
    @ObservationIgnored private var requestedTabID: String?

    /// Creates a hidden island for one display.
    /// - Parameters:
    ///   - displayID: The display it lives on.
    ///   - layout: Its sizes and corners.
    ///   - settings: Typed preferences.
    ///   - motion: The shared motion system.
    ///   - scheduler: Runs delayed actions.
    ///   - input: Esc, click-outside and tab-key monitors.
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
        // The pose rests where a hidden island would be.
        pose = FrameAnimator(IslandPose(layout: layout, presentation: .hidden))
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
        // Off screen, except for a level over a full-screen app. `showPopup` and `applyVisibility` see to it
        // that no level is up while anything else hides the island.
        case .hidden: popup?.showsOverFullScreen == true ? .popup : .hidden
        // The panel.
        case .open: .open
        // Resting, unless a popup is up.
        case .closed: popup == nil ? .closed : .popup
        // Peeking, unless a popup is up.
        case .peek: popup == nil ? .peek : .popup
        }
    }

    /// Whether the level after a volume or brightness key may show here: also over a full-screen app, but not
    /// while anything else hides the island, and not on the lock screen. Where it may not, the key is macOS's.
    public var showsLevels: Bool {
        // Full screen is the only reason a level gets past.
        !isLocked && hideReasons.isSubset(of: [.fullScreen])
    }

    /// Whether a card shown now would be seen here: at once, or as soon as the open panel closes or the Mac is
    /// unlocked. An island that's only out on request, with the shortcut, doesn't count: it hides again when its panel
    /// closes, and takes the card along. Where a card may not show, news is macOS's (`BannerHandover`).
    public var showsCards: Bool {
        // On screen, and with nothing that hides it.
        state != .hidden && hideReasons.isEmpty
    }

    /// The window frame for what's on screen now, or nil while hidden.
    public var currentFrame: CGRect? {
        // Hidden islands have no frame.
        presentation == .hidden ? nil : layout.windowFrame(for: presentation)
    }

    // MARK: Events

    /// Feeds an event to the island.
    /// - Parameter event: What happened.
    public func send(_ event: IslandEvent) {
        // On the lock screen nothing opens it: tabs can hold anything, a terminal included.
        guard !isLocked || [.show, .hide, .close].contains(event) else { return }
        // Some events need bookkeeping before the transition table runs.
        switch event {
        case .pointerEntered:
            // Remember the pointer is on the island.
            isPointerInside = true
            // Coming back cancels a pending exit or idle close.
            cancelExitAndIdle()
            // A popup card stays while the pointer is on it, and the panel doesn't open over it.
            if state != .open && popup?.card != nil {
                // Full size, no countdown.
                holdCard()
                // Not a peek.
                return
            }
            // An activity with buttons keeps the closed island as it is.
            if state == .closed && takesClicksWhileClosed { return }
            // After an intentional close, wait for the pointer to leave before peeking again.
            if hoverSuppressedUntilExit { return }
            // In notifications-only mode a closed island ignores hovering.
            if state == .closed && opensOnlyOnRequest { return }
            // With hover-to-open off it does too, unless hovering shows an activity's details.
            if state == .closed && !settings[CoreSettings.openOnHover] && !peekIsHeld { return }
        case .pointerExited:
            // Remember the pointer left.
            isPointerInside = false
            // Leaving clears the suppression.
            hoverSuppressedUntilExit = false
            // An open island starts its exit and idle countdowns.
            if state == .open { scheduleExitAndIdle() }
            // A popup card counts down again.
            if state != .open && popup?.card != nil { scheduleDismissal() }
        case .click:
            // Notifications-only mode never opens on a click (LOOK-11).
            if opensOnlyOnRequest { return }
        case .clickOutside:
            // Respect the "close when clicking elsewhere" switch, and pinning.
            if !settings[CoreSettings.closeOnClickOutside] || isPinned { return }
        case .exitDelayElapsed, .idleTimeoutElapsed:
            // A pinned panel stays open.
            if isPinned { return }
        case .toggle:
            // The shortcut shows an island hidden for a reason, until it closes again.
            if state == .hidden && !hideReasons.isEmpty {
                // Remember why it's on screen.
                isRevealed = true
                // Put it on screen closed; the toggle below then opens it.
                transition(to: .closed, because: .show)
            }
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

    /// Handles a mouse-down on the closed or peeking island (CORE-04).
    /// - Parameter clickCount: 1 for a single click, 2 for a double-click.
    /// - Returns: True when the click was used (so it shouldn't reach SwiftUI).
    public func handleClick(count clickCount: Int) -> Bool {
        // The lock screen's visitors can't click anything.
        guard !isLocked else { return true }
        // Inside the open panel, clicks belong to its buttons.
        guard state != .open else { return false }
        // So they do on a popup card.
        if popup?.card != nil { return false }
        // And on an activity with buttons.
        if state == .closed && takesClicksWhileClosed { return false }
        // An activity's hover view has its own buttons; the view opens the island on other clicks.
        if state == .peek && peekIsHeld { return false }
        // Notifications-only mode never opens on a click (LOOK-11).
        guard !opensOnlyOnRequest else { return false }
        // With double-click opening on, a single click does nothing (but is still ours).
        if settings[BehaviorSettings.doubleClickToOpen] && clickCount < 2 { return true }
        // Open.
        send(.click)
        // Used.
        return true
    }

    /// A click on an activity's hover view outside its buttons: opens the island under the same
    /// rules as a click on the island itself (double-click to open, notifications-only mode).
    /// - Parameter clickCount: 1 for a single click, 2 for the second click of a double-click.
    public func openFromHoverView(clickCount: Int) {
        // Only while the hover view is up.
        guard state == .peek else { return }
        // Notifications-only mode never opens on a click (LOOK-11).
        guard !opensOnlyOnRequest else { return }
        // With double-click opening on, a single click does nothing.
        if settings[BehaviorSettings.doubleClickToOpen] && clickCount < 2 { return }
        // Open.
        send(.click)
    }

    /// Handles a two-finger swipe over the island (BEH-07).
    /// - Parameters:
    ///   - swipe: The direction.
    ///   - inHeader: Whether it started in the notch row (where it can't be a content scroll).
    /// - Returns: True when the swipe did something.
    @discardableResult
    public func handleSwipe(_ swipe: IslandSwipe, inHeader: Bool) -> Bool {
        // Nor swipe.
        guard !isLocked else { return false }
        // The switch in Settings.
        guard settings[BehaviorSettings.swipeGestures] else { return false }
        // Pushing a popup card up puts it away.
        if swipe == .up, state != .open, popup?.card != nil {
            // Typing in it is over too.
            isTypingInCard = false
            // Away.
            dismissPopup()
            // Done.
            return true
        }
        // Each state reacts to different directions.
        switch (state, swipe) {
        case (.closed, .down), (.peek, .down):
            // Notifications-only mode never opens this way (LOOK-11).
            guard !opensOnlyOnRequest else { return false }
            // Pulling the island down opens it.
            send(.open)
            // Done.
            return true
        case (.closed, .left), (.closed, .right), (.peek, .left), (.peek, .right):
            // Sideways over the closed island goes to whoever wants it (track changes in M2).
            guard let onClosedSwipe else { return false }
            // Hand it over.
            onClosedSwipe(swipe)
            // Done.
            return true
        case (.open, .up) where inHeader:
            // Pushing the panel up closes it.
            send(.close)
            // Done.
            return true
        case (.open, .left) where inHeader, (.open, .right) where inHeader:
            // Sideways in the header changes tabs.
            stepTab(toward: swipe == .right ? 1 : -1)
            // Done.
            return true
        default:
            // Nothing for this combination.
            return false
        }
    }

    /// Whether the island opens only on request: notifications-only mode (LOOK-11).
    private var opensOnlyOnRequest: Bool {
        // The setting.
        settings[AppearanceSettings.notificationsOnly]
    }

    // MARK: Tabs

    /// Shows a tab in the open panel.
    /// - Parameter id: The tab's ID.
    public func selectTab(_ id: String) {
        // Skip no-op changes.
        guard id != selectedTabID else { return }
        // Animate the content swap and any size change.
        motion.perform(.content) {
            // Switch.
            selectedTabID = id
        }
        // The next tab may want other keys.
        updateKeys()
        // A small tick on the trackpad.
        motion.playHaptic(.step)
        // Remember it as the last used tab.
        onTabSelected?(id)
        // The panel's size may depend on the tab.
        onNeedsLayout?(true)
    }

    /// Opens the island on a tab, or closes it if it's already open there (per-tab shortcuts).
    /// - Parameter id: The tab's ID.
    public func openTab(_ id: String) {
        // Not on the lock screen, and not later because of it.
        guard !isLocked else { return }
        // Already showing it: the shortcut toggles it closed.
        if state == .open && selectedTabID == id {
            // Close.
            send(.close)
            // Done.
            return
        }
        // Already open on another tab: just switch.
        if state == .open {
            // Switch.
            selectTab(id)
            // Done.
            return
        }
        // Remember which tab to open on.
        requestedTabID = id
        // Open like the shortcut does (which also reveals a hidden island).
        send(.toggle)
    }

    /// Opens the island on a tab and leaves it open if it's already there (feature requests, a
    /// file dragged onto the island).
    /// - Parameter id: The tab's ID.
    public func showTab(_ id: String) {
        // Not on the lock screen.
        guard !isLocked else { return }
        // Already open: switch tabs if needed, never close.
        if state == .open {
            // Switch only when it's another tab.
            if selectedTabID != id { selectTab(id) }
            // Done.
            return
        }
        // Otherwise the same as opening from a shortcut.
        openTab(id)
    }

    /// Steps to the previous or next tab (arrows, swipes).
    /// - Parameter offset: -1 or +1.
    public func stepTab(_ offset: Int) {
        // The tabs in navigation order.
        let ids = navigableTabIDs?() ?? []
        // Nothing to step through.
        guard !ids.isEmpty else { return }
        // Where the current tab is; start before the first when unknown.
        let current = selectedTabID.flatMap { ids.firstIndex(of: $0) } ?? (offset > 0 ? -1 : 0)
        // Wrap around both ends.
        let next = ((current + offset) % ids.count + ids.count) % ids.count
        // Select it.
        selectTab(ids[next])
    }

    /// Steps to the tab on the left or on the right, wherever the language puts the first one.
    /// - Parameter side: -1 for left, +1 for right.
    private func stepTab(toward side: Int) {
        // In Arabic the next tab is on the left.
        stepTab(NSApplication.shared.userInterfaceLayoutDirection == .rightToLeft ? -side : side)
    }

    /// Selects the nth tab (⌘1…⌘9).
    /// - Parameter number: 1-based position.
    public func selectTab(number: Int) {
        // The tabs in navigation order.
        let ids = navigableTabIDs?() ?? []
        // Ignore numbers past the end.
        guard number >= 1, number <= ids.count else { return }
        // Select it.
        selectTab(ids[number - 1])
    }

    // MARK: Pinning, hiding and resizing

    /// Pins or unpins the open panel (BEH-08).
    /// - Parameter pinned: The new state.
    public func setPinned(_ pinned: Bool) {
        // Only an open panel can be pinned.
        let newValue = pinned && state == .open
        // Skip no-op changes.
        guard newValue != isPinned else { return }
        // Store it.
        isPinned = newValue
        // Pinning stops the countdowns; unpinning with the pointer away restarts them.
        if isPinned {
            // No more closing on its own.
            cancelExitAndIdle()
        } else if state == .open && !isPointerInside {
            // Behave as if the pointer just left.
            scheduleExitAndIdle()
        }
    }

    /// Replaces the reasons the island is hidden and shows or hides it to match.
    /// - Parameter reasons: The reasons; empty lets it show.
    public func setHideReasons(_ reasons: Set<IslandHideReason>) {
        // Store them (only on change, so views don't redraw for nothing).
        if reasons != hideReasons { hideReasons = reasons }
        // Show or hide.
        applyVisibility()
    }

    /// Starts, updates or ends a resize by dragging the panel corner (CORE-07).
    /// - Parameter size: The dragged size (body width, content height), or nil when the drag ended.
    public func setResizeOverride(_ size: CGSize?) {
        // Skip no-op changes.
        guard size != resizeOverride else { return }
        // Store it.
        resizeOverride = size
        // Follow the finger without animating.
        onNeedsLayout?(false)
    }

    /// Replaces the layout, animating when something is on screen.
    /// - Parameters:
    ///   - newLayout: The new layout.
    ///   - animated: Whether to animate (false while dragging the corner).
    public func applyLayout(_ newLayout: IslandLayout, animated: Bool) {
        // Settings don't know about the popup card on screen.
        var newLayout = newLayout
        // So its size carries over.
        newLayout.popupCard = layout.popupCard
        // Skip no-op updates.
        guard newLayout != layout else { return }
        // A hidden island just takes it.
        guard presentation != .hidden else {
            // Store it.
            layout = newLayout
            // Keep the pose in step, unless it's still fading out of sight.
            if !pose.isMoving { pose.jump(to: IslandPose(layout: newLayout, presentation: .hidden)) }
            // Done.
            return
        }
        // Without animation: resize the window to the new frame and swap at once.
        guard animated else {
            // The new frame.
            let frame = newLayout.windowFrame(for: presentation)
            // Let the window grow first.
            onFrameWillChange?(frame.union(layout.windowFrame(for: presentation)), true)
            // Swap.
            layout = newLayout
            // The pose follows at once.
            pose.jump(to: IslandPose(layout: newLayout, presentation: presentation))
            // Shrink to fit.
            onFrameDidSettle?(frame)
            // A held peek may have lost its activity.
            releasePeekIfNoLongerHeld()
            // Done.
            return
        }
        // Animate like any other change.
        commit(state: state, popup: popup, layout: newLayout, motion: .content)
        // A held peek may have lost its activity.
        releasePeekIfNoLongerHeld()
    }

    /// Treats a held peek whose activity went away (or stopped showing details) like any other
    /// peek: the hover countdown starts, or, with hover-to-open off, the island closes. Without
    /// this it would sit in peek until the pointer left.
    public func releasePeekIfNoLongerHeld() {
        // Only a peek with no countdown that nothing holds any more.
        guard state == .peek, hoverWork == nil, !peekIsHeld else { return }
        // Hovering opens: count down as if the pointer had just arrived.
        if settings[CoreSettings.openOnHover] && !opensOnlyOnRequest {
            // Start the countdown.
            startHoverDelay()
        } else {
            // Hovering doesn't open: back to resting.
            transition(to: .closed, because: .pointerExited)
        }
    }

    /// Puts the island into or out of its lock screen state.
    ///
    /// Going in, whatever is open or up is put away at once, without an animation: the caller shows the
    /// island above the lock screen right after this, and none of it may be seen there. Popup cards
    /// wait and come back when the Mac is unlocked.
    /// - Parameter locked: Whether the island is on the lock screen.
    public func setLocked(_ locked: Bool) {
        // Only on change.
        guard locked != isLocked else { return }
        // Kept.
        isLocked = locked
        // Back to normal.
        guard locked else {
            // The cards that waited, one after another.
            presentWaitingCard()
            // Done.
            return
        }
        // Nobody types here.
        isTypingInCard = false
        // The pointer doesn't matter any more.
        isPointerInside = false
        // The card that's up, or the one under a plain popup, waits.
        let cards = [coveredCard, popup].compactMap { $0 }.filter { $0.card != nil }
        // In front of the ones that waited already.
        line(up: cards, inFront: true)
        // It's among them.
        coveredCard = nil
        // No popup runs out later.
        popupWork?.cancel()
        // Forget it.
        popupWork = nil
        // Open or half open: closed, with everything that goes with it.
        if state == .open || state == .peek { transition(to: .closed, because: .close) }
        // Nothing is up.
        if popup != nil { commit(state: state, popup: nil, layout: layout, motion: .popup) }
        // At once, not in a moment.
        pose.finish()
        // The last frame of a popup is gone too.
        shownPopup = nil
    }

    /// Stops monitors and timers; call before dropping the controller.
    public func tearDown() {
        // Remove the input monitors.
        stopOpenMode()
        // Cancel the hover timer.
        hoverWork?.cancel()
        // Cancel the popup timer.
        popupWork?.cancel()
        // Cancel the fallback settle.
        settleWork?.cancel()
        // Drop callbacks so nothing calls back into a dead panel.
        onFrameWillChange = nil
        // Drop the settle callback too.
        onFrameDidSettle = nil
        // And the layout callback.
        onNeedsLayout = nil
        // Release the display link; a movement in flight lands where it was heading.
        pose.frameSource = nil
    }

    // MARK: Popups

    /// Shows a transient popup over the closed island, replacing any popup already up.
    ///
    /// A card that's being read (pointer on it) or typed in isn't replaced by another card: that one
    /// waits. The same goes for one behind the open panel, whose time starts when the panel closes. A
    /// plain popup covers a card only for its own short time, and another card does with the covered one what
    /// it would do with it on screen: it takes its place, or waits. A card that waits its turn never replaces
    /// another one, comes back after one that replaced it, and is only up while it can be seen.
    ///
    /// A newer card of the same group takes the older one's place, wherever that is. With the ID the older one had
    /// it's the same view, so a text field on it keeps its text, its cursor and the keyboard.
    /// - Parameter popup: What to show.
    public func showPopup(_ popup: IslandPopup) {
        // A hidden island shows nothing but a level, and that only over a full-screen app.
        guard state != .hidden || (popup.showsOverFullScreen && showsLevels) else {
            // What mustn't get lost waits until the island is back.
            if popup.waitsItsTurn { line(up: [popup]) }
            // Not shown.
            return
        }
        // An older one of its group that waits or is covered is old news, and must not come up after it.
        if let group = popup.group {
            // Not in the line any more.
            waitingCards.removeAll { $0.group == group }
            // Nor under a plain popup.
            if coveredCard?.group == group { coveredCard = nil }
        }
        // On the lock screen only what's made for it.
        if isLocked, popup.card != nil || !popup.showsWhenLocked {
            // Cards wait for the user to come back; a line of text is old news by then.
            if popup.card != nil { line(up: [popup]) }
            // Not shown.
            return
        }
        // Nobody would see it behind the open panel, and a card that's covered for a moment comes first.
        if popup.waitsItsTurn, state == .open || coveredCard != nil { return line(up: [popup]) }
        // Another card is covered by a plain popup.
        if popup.card != nil, let coveredCard {
            // It's in use, or nobody has seen it yet: wait for it.
            if coveredCardWasHeld || holdsCards { return line(up: [popup]) }
            // It makes room as it would on screen, and comes back if it mustn't get lost.
            if coveredCard.waitsItsTurn { line(up: [coveredCard]) }
            // It's old news now, and must not come up after this one.
            self.coveredCard = nil
        }
        // A card is up, and this isn't a newer version of it.
        if let current = self.popup, current.card != nil, popup.group == nil || popup.group != current.group {
            // Another card.
            if popup.card != nil {
                // The one on screen is in use, or this one lets others finish.
                if cardIsHeld || popup.waitsItsTurn {
                    // Wait for it.
                    line(up: [popup])
                    // Later.
                    return
                }
                // The one on screen makes room, and comes back if it mustn't get lost.
                if current.waitsItsTurn { line(up: [current]) }
            } else if isTypingInCard {
                // Never take a text field away for a volume bar.
                return
            } else {
                // Back once the plain one is done.
                coveredCard = current
                // Other cards may have to wait for it.
                coveredCardWasHeld = cardIsHeld
            }
        }
        // Show it.
        present(popup)
    }

    /// Has cards wait. Only the newest few do; when there are too many, the ones that mustn't get lost stay.
    /// - Parameters:
    ///   - cards: The cards, in the order they come up.
    ///   - inFront: Whether they come before the ones that wait already.
    private func line(up cards: [IslandPopup], inFront: Bool = false) {
        // Before the others, or after them.
        let all = inFront ? cards + waitingCards : waitingCards + cards
        // The ones that mustn't get lost go last. They have time, and a message shouldn't wait for them.
        waitingCards = all.filter { !$0.waitsItsTurn } + all.filter(\.waitsItsTurn)
        // The oldest go when there are too many.
        waitingCards.removeFirst(max(waitingCards.count - Self.waitingCardLimit, 0))
    }

    /// Has the cards wait that mustn't get lost, because nobody can see them from now on. Others stay where they
    /// are: behind the open panel until it closes, and on a hidden island their time runs out.
    /// - Returns: What's left in the slot.
    private func lineUpUnseenCards() -> IslandPopup? {
        // The one under a plain popup.
        if let coveredCard, coveredCard.waitsItsTurn {
            // Not there any more.
            self.coveredCard = nil
            // It comes back later.
            line(up: [coveredCard])
        }
        // The one on screen, if it's such a card.
        guard let popup, popup.waitsItsTurn else { return popup }
        // Its time doesn't run while it waits.
        popupWork?.cancel()
        // Forget the timer.
        popupWork = nil
        // It comes back later, for its whole time.
        line(up: [popup])
        // Nothing.
        return nil
    }

    /// Shows the first card that waits, now that it can be seen. One that's in the slot already goes first, and its
    /// time starts now.
    private func presentWaitingCard() {
        // Not on the lock screen, on a hidden island or behind the open panel.
        guard !isLocked, state == .closed || state == .peek else { return }
        // It was behind the panel, where no time runs. Under the pointer it still doesn't.
        if popup?.card != nil, popupWork == nil { return scheduleDismissal() }
        // Not over another popup.
        guard popup == nil, !waitingCards.isEmpty else { return }
        // Its turn.
        present(waitingCards.removeFirst())
    }

    /// Puts a popup in the slot and starts its countdown.
    /// - Parameter popup: What to show.
    private func present(_ popup: IslandPopup) {
        // Cancel the previous popup's timer.
        popupWork?.cancel()
        // Another card has a text field of its own, and nobody has clicked that one yet.
        if popup.id != self.popup?.id { isTypingInCard = false }
        // A popup of the same group is up: swap its content in place, with no new transition.
        if let group = popup.group, self.popup?.group == group, self.popup?.card == nil, popup.card == nil {
            // The slot.
            self.popup = popup
            // What's drawn.
            shownPopup = popup
        } else {
            // Room for its card, unless that waits for the pointer.
            var newLayout = layout
            // The pointer may be there already.
            newLayout.popupCard = popup.card.flatMap { $0.expandsOnHover && !isPointerInside ? nil : cardSize($0) }
            // Animate it in.
            commit(state: state, popup: popup, layout: newLayout, motion: .popup)
        }
        // Remove it after its duration.
        scheduleDismissal()
    }

    /// Starts the countdown of the popup on screen, unless its card is in use.
    private func scheduleDismissal() {
        // Replace an older countdown.
        popupWork?.cancel()
        // Nothing up, or something being read or behind the panel.
        guard let popup, !cardIsHeld else {
            // No countdown.
            popupWork = nil
            // Later.
            return
        }
        // Remove it after its duration.
        popupWork = scheduler.schedule(after: popup.duration) { [weak self] in
            // Only this popup; a newer one has its own timer.
            self?.dismissPopup(id: popup.id)
        }
    }

    /// Removes the popup, or shows the card that waited for it.
    /// - Parameter id: Only remove this popup; nil removes whatever is up.
    public func dismissPopup(id: UUID? = nil) {
        // One that's waiting or covered simply never comes back.
        if let id {
            // Not in the line any more.
            waitingCards.removeAll { $0.id == id }
            // Nor under a plain popup.
            if coveredCard?.id == id { coveredCard = nil }
        }
        // Nothing up, or a different popup is up.
        guard let popup, id == nil || popup.id == id else { return }
        // Cancel its timer.
        popupWork?.cancel()
        // Forget the timer.
        popupWork = nil
        // Nobody types in it any more.
        isTypingInCard = false
        // The next one in line waits on while nobody would see it: on a hidden island, and behind the open panel
        // if it mustn't get lost.
        let first = state == .hidden ? nil : waitingCards.first { state != .open || !$0.waitsItsTurn }
        // The card it covered goes before that.
        if !isLocked, let next = coveredCard ?? first {
            // Taken from under the popup, or out of the line.
            if coveredCard != nil { coveredCard = nil } else { waitingCards.removeAll { $0.id == next.id } }
            // Straight on to it.
            present(next)
            // Done.
            return
        }
        // Animate it out.
        commit(state: state, popup: nil, layout: layout, motion: .popup)
    }

    /// Whether the card in the slot stays there: the pointer is on it, its text field has the keyboard, or it's behind
    /// the open panel, where nobody has seen it yet.
    private var cardIsHeld: Bool {
        // A card, and one of the reasons.
        popup?.card != nil && holdsCards
    }

    /// Whether there's a reason for a card to stay, whether it's in the slot or under a plain popup.
    private var holdsCards: Bool {
        // Behind the panel, being read, or typed in.
        state == .open || isPointerInside || isTypingInCard
    }

    /// Whether clicks on the closed island belong to an activity's own buttons.
    private var takesClicksWhileClosed: Bool {
        // Ask the owner; no hook means never.
        closedTakesClicks?() ?? false
    }

    /// Whether a text field on the island may take the keyboard: in the open panel, or on a card with one.
    public var allowsTyping: Bool {
        // The panel, or the card on screen.
        state == .open || (presentation == .popup && popup?.card?.takesTyping == true)
    }

    /// Whether the island keeps the keyboard it has. A card's text field only does once somebody types in it: when the
    /// panel closes and a message comes out from behind it, typing goes back to the front app.
    public var keepsKeyboard: Bool {
        // The panel, or a card that's being answered.
        allowsTyping && (state == .open || isTypingInCard)
    }

    /// The pointer reached a card: stop its countdown and show all of it.
    private func holdCard() {
        // No countdown while it's read.
        popupWork?.cancel()
        // Forget it.
        popupWork = nil
        // Only a card that started small has to grow.
        guard let card = popup?.card, layout.popupCard == nil else { return }
        // Room for it.
        var newLayout = layout
        // All of it.
        newLayout.popupCard = cardSize(card)
        // Grow.
        commit(state: state, popup: popup, layout: newLayout, motion: .popup)
    }

    /// The keyboard went to a card's text field, or away from it.
    /// - Parameter isTyping: Whether it has the keyboard.
    public func setTypingInCard(_ isTyping: Bool) {
        // Only a card on screen can take it.
        let newValue = isTyping && state != .open && popup?.card != nil
        // Skip no-op changes.
        guard newValue != isTypingInCard else { return }
        // Remember it.
        isTypingInCard = newValue
        // Count down again, or stop.
        scheduleDismissal()
    }

    /// A card's size with the minimal layout's scale.
    /// - Parameter card: The card.
    private func cardSize(_ card: IslandPopupCard) -> CGSize {
        // The scale from the settings.
        let scale = IslandServices.minimalScale(in: settings)
        // Whole points.
        return CGSize(width: (card.size.width * scale).rounded(), height: (card.size.height * scale).rounded())
    }

    // MARK: Transitions

    /// Shows or hides the island to match its hide reasons.
    private func applyVisibility() {
        // Hidden when there's a reason and it isn't revealed on request.
        let shouldHide = !hideReasons.isEmpty && !isRevealed
        // A level only gets past full screen; anything else that hides the island takes it along.
        if shouldHide && !showsLevels && popup?.showsOverFullScreen == true { dismissPopup() }
        // Hide if showing.
        if shouldHide && state != .hidden {
            // Take it off screen.
            transition(to: .hidden, because: .hide)
        } else if !shouldHide && state == .hidden {
            // Put it on screen.
            transition(to: .closed, because: .show)
            // With the first card that waited for that.
            presentWaitingCard()
        }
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
        // Leaving open removes the monitors and countdowns, and unpins.
        if previous == .open && next != .open {
            // Tear down open-only machinery.
            stopOpenMode()
            // A closed panel isn't pinned.
            isPinned = false
        }
        // Closing on purpose under the pointer shouldn't bounce straight back into peek.
        if next == .closed && isPointerInside && [.escape, .toggle, .close, .clickOutside].contains(event) {
            // Wait for the pointer to leave first.
            hoverSuppressedUntilExit = true
        }
        // Opening covers a card, so nobody types in it.
        if next == .open { isTypingInCard = false }
        // Nor does its time run until it can be seen again. A plain popup's does: a volume bar is old news by then.
        if next == .open, popup?.card != nil {
            // No countdown.
            popupWork?.cancel()
            // Forget it.
            popupWork = nil
        }
        // Opening picks its tab before the panel draws.
        if next == .open && previous != .open {
            // A requested tab wins, then the default-tab rule, then the current tab.
            if let tab = requestedTabID ?? tabOnOpen?() {
                // Use it without animation; the panel isn't on screen yet.
                selectedTabID = tab
            }
            // The request is used up.
            requestedTabID = nil
        }
        // Pick the motion for this change.
        let kind: MotionKind = Self.motionKind(from: previous, to: next)
        // Log the change (no user data involved).
        Log.island.debug(
            "display \(self.displayID): \(previous.rawValue, privacy: .public) → \(next.rawValue, privacy: .public) (\(event.rawValue, privacy: .public))"
        )
        // The panel's size may depend on the tab just picked.
        if next == .open && previous != .open { onNeedsLayout?(false) }
        // A card that mustn't get lost isn't used up behind the panel or on a hidden island.
        let kept = next == .open || next == .hidden ? lineUpUnseenCards() : popup
        // Apply the state through the motion system.
        commit(state: next, popup: kept, layout: layout, motion: kind)
        // Opening and closing tap the trackpad.
        if (next == .open) != (previous == .open) { motion.playHaptic(.transition) }
        // Entering peek starts the hover countdown.
        if next == .peek {
            // Count down to opening.
            startHoverDelay()
        }
        // Entering open installs the monitors.
        if next == .open && previous != .open {
            // Esc, click outside, tab keys (only when opened on purpose), idle.
            startOpenMode(intentional: event != .hoverDelayElapsed)
        }
        // A revealed island goes back into hiding once it closes.
        if next == .closed && previous == .open && isRevealed {
            // No longer revealed.
            isRevealed = false
            // Hide again if the reason still holds.
            applyVisibility()
        }
        // What waited behind the panel comes out, for its whole time.
        if previous == .open && next == .closed { presentWaitingCard() }
    }

    /// Applies new state inside an animation and arranges for the settle callback.
    /// - Parameters:
    ///   - newState: The base state to apply.
    ///   - newPopup: The popup slot to apply.
    ///   - newLayout: The layout to apply.
    ///   - kind: Which spring to use.
    private func commit(
        state newState: IslandState, popup newPopup: IslandPopup?, layout newLayout: IslandLayout,
        motion kind: MotionKind
    ) {
        // What's on screen now.
        let from = presentation
        // What will be on screen.
        let to = Self.presentation(state: newState, popup: newPopup)
        // The frames before and after; hidden ones don't count.
        let frames = [
            from == .hidden ? nil : layout.windowFrame(for: from), to == .hidden ? nil : newLayout.windowFrame(for: to),
        ]
        .compactMap { $0 }
        // Let the panel grow its window before the island grows.
        if let union = frames.reduce(nil, { (partial: CGRect?, frame) in partial?.union(frame) ?? frame }) {
            // Fit both.
            onFrameWillChange?(union, to != .hidden)
        }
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
        // Replace any earlier fallback; scheduled first so a pose that lands at once cancels it.
        settleWork?.cancel()
        // Settle anyway if the pose never lands (e.g. its window gets no frames).
        settleWork = scheduler.schedule(after: Self.settleFallbackDelay) { [weak self] in
            // Land the pose where it was heading; its completion settles.
            self?.pose.finish()
            // Settle here too, in case the pose had nothing left to do.
            self?.settle(current)
        }
        // The base state, without a SwiftUI animation: a running one would pace every frame of
        // the island on SwiftUI's uneven clock, which makes it judder.
        state = newState
        // The popup slot.
        popup = newPopup
        // A new popup is what shows until it has faded out.
        if let newPopup { shownPopup = newPopup }
        // The layout, if it changed.
        if layout != newLayout { layout = newLayout }
        // The outline and the content fades follow the motion's curve, one display refresh at a time.
        pose.animate(to: IslandPose(layout: newLayout, presentation: to), curve: motion.curve(for: kind)) {
            [weak self] in
            // The pose has landed: the transition is over.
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
        // A popup that has faded out is gone.
        if popup == nil { shownPopup = nil }
        // Tell the panel.
        onFrameDidSettle?(currentFrame)
    }

    // MARK: Timers and monitors

    /// Whether the current peek is an activity's hover view that doesn't open on its own.
    private var peekIsHeld: Bool {
        // Ask the owner; no hook means never.
        holdsPeek?() ?? false
    }

    /// Starts the countdown from peek to open.
    private func startHoverDelay() {
        // An activity's hover view stays until the pointer leaves or the user clicks.
        guard !peekIsHeld else { return }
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

    /// A text field in the island took the keyboard: ← and → move its cursor instead of the tabs.
    public func typingBegan() {
        // Noted.
        hasKeyboard = true
        // Given back until the island opens again.
        input.releaseArrows()
        // A terminal gets the rest as well.
        updateKeys()
    }

    /// The keyboard went elsewhere.
    public func typingEnded() {
        // Noted.
        hasKeyboard = false
        // The island's own keys work again.
        updateKeys()
    }

    /// Gives every key to a tab that wants them while it has the keyboard, and takes them back afterwards.
    /// The island stays open in between: reading a build's output isn't idling.
    private func updateKeys() {
        // Open, with the keyboard, on such a tab.
        let wantsKeys = monitorsActive && hasKeyboard && selectedTabID.map { tabTakesAllKeys?($0) ?? false } ?? false
        // No change.
        guard wantsKeys != tabHasAllKeys else { return }
        // Noted.
        tabHasAllKeys = wantsKeys
        // The tab's now.
        if wantsKeys {
            // Esc, ⌘K and the arrows.
            input.releaseKeys()
            // No countdown.
            return cancelExitAndIdle()
        }
        // Closed: the next opening starts afresh.
        guard monitorsActive else { return }
        // Watched again, from the start.
        monitorsActive = false
        // The same as when it opened.
        startOpenMode(intentional: openedIntentionally)
        // Another tab's text field still needs its arrows.
        if hasKeyboard { input.releaseArrows() }
        // The pointer left in the meantime.
        if !isPointerInside { scheduleExitAndIdle() }
    }

    /// A key was pressed in the island: it's being used, so the idle countdown starts over.
    public func keyPressed() {
        // Nothing to restart while the pointer is inside, or with no timeout.
        guard idleWork != nil else { return }
        // From the top.
        scheduleIdle()
    }

    /// Installs open-only machinery: input monitors and the idle countdown.
    /// - Parameter intentional: Opened by a click, shortcut or swipe rather than by hovering, so
    ///   the tab keys are wanted.
    private func startOpenMode(intentional: Bool) {
        // Install the monitors once.
        if !monitorsActive {
            // Esc and clicks elsewhere always close.
            var handlers = IslandInputHandlers(
                onEscape: { [weak self] in
                    // Esc closes.
                    self?.send(.escape)
                },
                onClickOutside: { [weak self] in
                    // A click elsewhere closes.
                    self?.send(.clickOutside)
                })
            // Tab keys only when the island was opened on purpose.
            if intentional {
                // ⌘1…⌘9 pick a tab.
                handlers.onTabNumber = { [weak self] number in
                    // Select it.
                    self?.selectTab(number: number)
                }
                // ←/→ step through tabs.
                handlers.onArrow = { [weak self] offset in
                    // Step.
                    self?.stepTab(toward: offset)
                }
            }
            // ⌘K opens the palette, when it's on and the island was opened on purpose.
            if intentional { handlers.onPalette = onPaletteKey?() }
            // Start watching.
            input.start(handlers)
            // Remember they're installed.
            monitorsActive = true
            // And how.
            openedIntentionally = intentional
            // A terminal may have the keyboard already.
            updateKeys()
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
        // Nobody has the keys.
        tabHasAllKeys = false
        // Cancel the countdowns.
        cancelExitAndIdle()
    }

    /// Starts the exit countdown (if enabled) and the idle countdown after the pointer leaves.
    private func scheduleExitAndIdle() {
        // Replace older countdowns.
        cancelExitAndIdle()
        // A pinned panel never closes on its own, nor does a terminal that's being used.
        guard !isPinned, !tabHasAllKeys else { return }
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
        // Never, pinned or a terminal in use: no timer at all.
        guard timeout > 0, !isPinned, !tabHasAllKeys else {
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
