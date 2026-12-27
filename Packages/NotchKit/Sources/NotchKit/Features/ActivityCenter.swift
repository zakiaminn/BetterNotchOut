// CoreGraphics provides CGFloat and CGSize.
import CoreGraphics
// NotchUI provides RGBAColor.
import NotchUI
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides AnyView.
import SwiftUI

/// How important a live activity is; the closed island shows the highest first.
///
/// HUD popups (volume, brightness) use the popup slot instead of an activity, so they have no
/// constant here. Features may pick values in between.
public struct ActivityPriority: RawRepresentable, Comparable, Hashable, Sendable {
    /// Higher wins.
    public let rawValue: Int

    /// Creates a priority.
    /// - Parameter rawValue: Higher wins.
    public init(rawValue: Int) {
        // Store it.
        self.rawValue = rawValue
    }

    /// Orders priorities by their numbers.
    public static func < (lhs: ActivityPriority, rhs: ActivityPriority) -> Bool {
        // Compare the raw numbers.
        lhs.rawValue < rhs.rawValue
    }

    /// An incoming call.
    public static let incomingCall = ActivityPriority(rawValue: 1200)
    /// An AI agent waiting for approval.
    public static let agentApproval = ActivityPriority(rawValue: 1100)
    /// Face Unlock looking for the user.
    public static let faceUnlock = ActivityPriority(rawValue: 1000)
    /// A timer about to end or ringing.
    public static let timerEnding = ActivityPriority(rawValue: 900)
    /// A meeting about to start.
    public static let meetingCountdown = ActivityPriority(rawValue: 700)
    /// A screen recording in progress.
    public static let screenRecording = ActivityPriority(rawValue: 600)
    /// A long command or build that finished.
    public static let commandResult = ActivityPriority(rawValue: 500)
    /// A download in progress.
    public static let download = ActivityPriority(rawValue: 400)
    /// Music or video playing.
    public static let nowPlaying = ActivityPriority(rawValue: 300)
    /// A stock ticker.
    public static let stockTicker = ActivityPriority(rawValue: 200)
    /// A clock.
    public static let clock = ActivityPriority(rawValue: 100)
}

/// Something happening now that the closed island shows beside the notch (CORE-09): music
/// playing, a timer running, a call ringing.
///
/// An activity brings its own views for each way the island can show it:
/// - `leading` and `trailing` fill the two wings when it has the island to itself;
/// - `minimal` fills one wing when it shares the island with another activity (split);
/// - `expanded`, if any, is the hover view shown below the notch while the pointer rests on the
///   island (the Now Playing mini player, MUS-02).
public struct LiveActivity: Identifiable {
    /// Stable key, unique across features (prefix it with the feature ID).
    public let id: String
    /// Where it ranks against other activities.
    public var priority: ActivityPriority
    /// The tab "open on current activity" jumps to (CORE-06), if any.
    public var tabID: String?
    /// The color of the thin line it leaves under a popup; nil uses the island's primary color.
    public var accent: RGBAColor?
    /// Points each wing needs for the compact views, before the minimal layout's scale.
    public var wingWidth: CGFloat
    /// The hover view's size below the notch row (width of the whole body, height below the notch
    /// row), before scaling; nil when the activity has no hover view.
    public var expandedSize: CGSize?
    /// The view on the left wing when the activity has the island to itself.
    public let leading: @MainActor () -> AnyView
    /// The view on the right wing when the activity has the island to itself.
    public let trailing: @MainActor () -> AnyView
    /// The view on one wing when two activities split the island.
    public let minimal: @MainActor () -> AnyView
    /// The hover view, if any.
    public let expanded: (@MainActor () -> AnyView)?
    /// Handles sideways swipes over the closed island (next or previous track), if wanted.
    public let onSwipe: (@MainActor (IslandSwipe) -> Void)?
    /// Height of a strip under the notch row on the closed island (lyrics "below the notch"),
    /// before scaling; 0 when the activity has no strip.
    public var belowHeight: CGFloat
    /// The strip's view, if any.
    public let below: (@MainActor () -> AnyView)?
    /// The closed views have buttons of their own (answer, decline): while this activity is on top,
    /// clicks on the closed island go to them and resting the pointer there doesn't open the panel.
    public let takesClicks: Bool
    /// Whether it may be shown on the lock screen, where anybody can read it (LOCK-01).
    public let showsWhenLocked: Bool

    /// Creates an activity.
    /// - Parameters:
    ///   - id: Stable key.
    ///   - priority: Where it ranks.
    ///   - tabID: The tab to open on, if any.
    ///   - accent: The line's color under popups.
    ///   - wingWidth: Points each wing needs.
    ///   - expandedSize: The hover view's size, if it has one.
    ///   - leading: The left wing's view.
    ///   - trailing: The right wing's view.
    ///   - minimal: The one-wing view for a split island.
    ///   - expanded: The hover view, if any.
    ///   - onSwipe: Handles sideways swipes, if wanted.
    ///   - belowHeight: The strip's height under the notch row, if it has one.
    ///   - below: The strip's view, if any.
    ///   - takesClicks: Whether the closed views have buttons.
    ///   - showsWhenLocked: Whether it may be shown on the lock screen.
    public init(
        id: String,
        priority: ActivityPriority,
        tabID: String? = nil,
        accent: RGBAColor? = nil,
        wingWidth: CGFloat = 30,
        expandedSize: CGSize? = nil,
        leading: @escaping @MainActor () -> some View,
        trailing: @escaping @MainActor () -> some View,
        minimal: @escaping @MainActor () -> some View,
        expanded: (@MainActor () -> AnyView)? = nil,
        onSwipe: (@MainActor (IslandSwipe) -> Void)? = nil,
        belowHeight: CGFloat = 0,
        below: (@MainActor () -> AnyView)? = nil,
        takesClicks: Bool = false,
        showsWhenLocked: Bool = false
    ) {
        // Store the key.
        self.id = id
        // Store the rank.
        self.priority = priority
        // Store the tab.
        self.tabID = tabID
        // Store the accent.
        self.accent = accent
        // Store the wing width.
        self.wingWidth = wingWidth
        // A hover view needs a size, and a size needs a hover view.
        self.expandedSize = expanded == nil ? nil : expandedSize
        // Erase the left wing's view type.
        self.leading = { AnyView(leading()) }
        // Erase the right wing's view type.
        self.trailing = { AnyView(trailing()) }
        // Erase the split view's type.
        self.minimal = { AnyView(minimal()) }
        // Store the hover view.
        self.expanded = expanded
        // Store the swipe handler.
        self.onSwipe = onSwipe
        // A strip needs a height, and a height needs a strip.
        self.belowHeight = below == nil ? 0 : max(0, belowHeight)
        // Store the strip.
        self.below = below
        // Store whether it has buttons.
        self.takesClicks = takesClicks
        // Kept to the unlocked Mac unless said otherwise.
        self.showsWhenLocked = showsWhenLocked
    }
}

/// What the closed island shows right now: one activity across both wings, two activities
/// sharing them, or none.
public struct ActivityArrangement {
    /// The activity on top, if any.
    public let primary: LiveActivity?
    /// The second activity when the island is split, shown on the right wing.
    public let secondary: LiveActivity?

    /// No activity at all.
    @MainActor public static let empty = ActivityArrangement(primary: nil, secondary: nil)

    /// Whether two activities share the island.
    public var isSplit: Bool {
        // Split means a second activity is shown.
        secondary != nil
    }
}

/// The parts of the arrangement the island's size depends on, so layouts are recomputed only
/// when one of them changes.
public struct ActivityLayoutKey: Equatable, Sendable {
    /// Points each wing needs; 0 without an activity.
    public var wingWidth: CGFloat
    /// The hover view's size, if the top activity has one.
    public var expandedSize: CGSize?
    /// The top activity's strip under the notch row; 0 without one.
    public var belowHeight: CGFloat = 0

    /// No activity.
    public static let none = ActivityLayoutKey(wingWidth: 0, expandedSize: nil)
}

/// Every live activity features have posted, and which ones the closed island shows (CORE-09).
///
/// Shared by every display. Features post activities through `FeatureContext.showActivity`, and
/// popups through `FeatureContext.showPopup`, which this center forwards to the displays.
@MainActor
@Observable
public final class ActivityCenter {
    /// Posted activities, in the order they were first posted.
    public private(set) var activities: [LiveActivity] = []
    /// Two activities may share the island, one on each wing (CORE-09).
    public var allowsSplit = true
    /// Whether the island is on the lock screen: only activities made for it are shown then.
    public internal(set) var isLocked = false

    /// Delivers popups to the displays; set by the app, nil in tests.
    @ObservationIgnored public var popupHandler: (@MainActor (IslandPopup) -> Void)?
    /// Takes a popup down early on every display; set by the app, nil in tests.
    @ObservationIgnored public var dismissPopupHandler: (@MainActor (UUID) -> Void)?
    /// Keeps popups for later. Set by the feature that holds them while a Focus is on, nil otherwise.
    @ObservationIgnored public var popupHold: PopupHold?
    /// Plays the sound for a kind of news; set by the feature that has the sounds, nil otherwise.
    @ObservationIgnored public var alertSoundHandler: (@MainActor (AlertKind) -> Void)?
    /// Opens the island under the pointer on a tab; set by the app, nil in tests.
    @ObservationIgnored public var openTabHandler: (@MainActor (String) -> Void)?
    /// What ⌘K does while the island is open; set by the palette while it's on, nil otherwise.
    @ObservationIgnored public var paletteKeyHandler: (@MainActor () -> Void)?
    /// Gives the open island under the pointer the keyboard; set by the app, nil in tests.
    @ObservationIgnored public var typingHandler: (@MainActor () -> Void)?
    /// Closes the island under the pointer; set by the app, nil in tests.
    @ObservationIgnored public var closeIslandHandler: (@MainActor () -> Void)?
    /// Opens the settings window at a page, or a row of it ("island#openOnHover"); set by the app, nil in tests.
    @ObservationIgnored public var settingsHandler: (@MainActor (String) -> Void)?
    /// Where files dragged onto the island go (FILE-01), or nil when no feature takes them.
    public internal(set) var fileDropTarget: IslandFileDropTarget?
    /// Whether a level or a card would be seen right now; the displays keep it current.
    @ObservationIgnored public let islandReach: IslandReach
    /// Decides who shows the news of a macOS banner: an island or macOS. One for all features, because macOS has one
    /// window for all banners.
    @ObservationIgnored public let bannerHandover: BannerHandover

    /// Creates an empty center.
    /// - Parameters:
    ///   - islandReach: What would be seen on an island; tests bring one with a pointer of their own.
    ///   - now: The time for the banners; tests bring their own.
    public init(
        islandReach: IslandReach = IslandReach(), now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) {
        // Kept.
        self.islandReach = islandReach
        // It asks the same note.
        bannerHandover = BannerHandover(reach: islandReach, now: now)
    }

    /// Posts an activity, or updates the one with the same ID in place (keeping its rank among
    /// equals).
    /// - Parameter activity: The activity.
    public func set(_ activity: LiveActivity) {
        // Update in place when it exists.
        if let index = activities.firstIndex(where: { $0.id == activity.id }) {
            // Replace it where it is, so ties keep their order.
            activities[index] = activity
        } else {
            // New activities go last among equals.
            activities.append(activity)
        }
    }

    /// Removes an activity by ID; unknown IDs are ignored.
    /// - Parameter id: The activity to remove.
    public func remove(id: String) {
        // Only write when something is removed, so views don't redraw for nothing.
        guard activities.contains(where: { $0.id == id }) else { return }
        // Filter it out.
        activities.removeAll { $0.id == id }
    }

    /// The activity with an ID, if posted.
    /// - Parameter id: The activity's key.
    public func activity(id: String) -> LiveActivity? {
        // Linear search; there are a handful at most.
        activities.first { $0.id == id }
    }

    /// What the closed island shows now.
    public var arrangement: ActivityArrangement {
        // Rank the posted activities; on the lock screen only the ones made for it.
        Self.arrange(isLocked ? activities.filter(\.showsWhenLocked) : activities, allowsSplit: allowsSplit)
    }

    /// The size-relevant summary of the arrangement.
    public var layoutKey: ActivityLayoutKey {
        // The current arrangement.
        let arrangement = arrangement
        // Nothing shown: no wings, no hover view.
        guard let primary = arrangement.primary else { return .none }
        // Wide enough for both activities when split.
        let wing = max(primary.wingWidth, arrangement.secondary?.wingWidth ?? 0)
        // The top activity's hover view decides the hover size.
        return ActivityLayoutKey(
            wingWidth: wing, expandedSize: primary.expandedSize, belowHeight: primary.belowHeight)
    }

    /// Ranks activities: highest priority first; among equals, the one posted first.
    /// - Parameters:
    ///   - activities: Activities in posting order.
    ///   - allowsSplit: Whether a second activity may share the island.
    public static func arrange(_ activities: [LiveActivity], allowsSplit: Bool) -> ActivityArrangement {
        // Sort by priority, keeping posting order among equals (enumerated offsets break ties).
        let ranked = activities.enumerated().sorted { lhs, rhs in
            // Higher priority first.
            if lhs.element.priority != rhs.element.priority { return lhs.element.priority > rhs.element.priority }
            // Then earlier posted first.
            return lhs.offset < rhs.offset
        }.map(\.element)
        // The top one, if any.
        let primary = ranked.first
        // The runner-up shares the island only when splitting is allowed.
        let secondary = allowsSplit && ranked.count > 1 ? ranked[1] : nil
        // Combine.
        return ActivityArrangement(primary: primary, secondary: secondary)
    }

    /// Hands a sideways swipe over the closed island to the top activity.
    /// - Parameter swipe: The direction.
    public func handleSwipe(_ swipe: IslandSwipe) {
        // The top activity, if it takes swipes.
        arrangement.primary?.onSwipe?(swipe)
    }

    /// Shows a popup on the displays (the one with the pointer, by default).
    /// - Parameter popup: What to show.
    public func post(_ popup: IslandPopup) {
        // Kept for later.
        if let popupHold, popupHold.holds(popup.importance) { return popupHold.keep(popup) }
        // Forward to the app's handler, when there is one.
        popupHandler?(popup)
        // News can be heard too.
        if let kind = popup.alert { alertSoundHandler?(kind) }
    }

    /// Takes a popup down before its time, wherever it's up or waiting, also when it's kept for later.
    /// - Parameter id: The popup.
    public func dismissPopup(id: UUID) {
        // Forward to the app's handler, when there is one.
        dismissPopupHandler?(id)
        // Not later either.
        popupHold?.drop(id)
    }
}
