// CoreGraphics provides CGRect and CGSize.
import CoreGraphics
// SwiftUI provides the views activities carry.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// Builds a test activity with empty views.
/// - Parameters:
///   - id: Its key.
///   - priority: Its rank.
///   - wing: Points each wing needs.
///   - expanded: Whether it has a hover view.
///   - onSwipe: Its swipe handler, if any.
@MainActor
func makeActivity(
    _ id: String, _ priority: ActivityPriority, wing: CGFloat = 30, expanded: Bool = false,
    onSwipe: (@MainActor (IslandSwipe) -> Void)? = nil
) -> LiveActivity {
    // The hover view, when wanted.
    var hover: (@MainActor () -> AnyView)?
    // Only for activities that have one.
    if expanded {
        // A plain color stands in for the view.
        hover = { @MainActor in AnyView(Color.white) }
    }
    // Plain colors stand in for real views.
    return LiveActivity(
        id: id, priority: priority, wingWidth: wing,
        expandedSize: CGSize(width: 360, height: 72),
        leading: { Color.red }, trailing: { Color.green }, minimal: { Color.blue },
        expanded: hover, onSwipe: onSwipe)
}

/// Tests for the live activity coordinator (CORE-09).
@MainActor
@Suite("Live activities")
struct ActivityTests {
    /// The highest priority shows; equals keep posting order.
    @Test func ranking() {
        // Three activities, two tied.
        let activities = [
            makeActivity("music", .nowPlaying), makeActivity("call", .incomingCall),
            makeActivity("download", .nowPlaying),
        ]
        // Without splitting.
        let single = ActivityCenter.arrange(activities, allowsSplit: false)
        // The call wins.
        #expect(single.primary?.id == "call")
        // Nothing shares the island.
        #expect(single.secondary == nil)
        // With splitting.
        let split = ActivityCenter.arrange(activities, allowsSplit: true)
        // The earlier of the tied pair is the runner-up.
        #expect(split.secondary?.id == "music")
        // It counts as split.
        #expect(split.isSplit)
        // No activities, no arrangement.
        #expect(ActivityCenter.arrange([], allowsSplit: true).primary == nil)
    }

    /// Updating an activity keeps its place among equals; removing takes it away.
    @Test func updateInPlace() {
        // An empty center.
        let center = ActivityCenter()
        // Two equals.
        center.set(makeActivity("a", .nowPlaying))
        // The second.
        center.set(makeActivity("b", .nowPlaying))
        // Update the first with a wider wing.
        center.set(makeActivity("a", .nowPlaying, wing: 44))
        // Still first.
        #expect(center.arrangement.primary?.id == "a")
        // Its new width drives the layout.
        #expect(center.layoutKey.wingWidth == 44)
        // Remove it.
        center.remove(id: "a")
        // The other takes over.
        #expect(center.arrangement.primary?.id == "b")
        // Unknown IDs are ignored.
        center.remove(id: "nope")
        // Still one.
        #expect(center.activities.count == 1)
    }

    /// The layout key covers both split activities and only the top one's hover view.
    @Test func layoutKey() {
        // An empty center.
        let center = ActivityCenter()
        // Nothing posted: no wings.
        #expect(center.layoutKey == .none)
        // A narrow activity with a hover view on top.
        center.set(makeActivity("top", .timerEnding, wing: 30, expanded: true))
        // A wider one below.
        center.set(makeActivity("low", .nowPlaying, wing: 50, expanded: true))
        // Split: wide enough for both.
        #expect(center.layoutKey.wingWidth == 50)
        // The hover view is the top one's.
        #expect(center.layoutKey.expandedSize == CGSize(width: 360, height: 72))
        // Without splitting the runner-up doesn't count.
        center.allowsSplit = false
        // Only the top one's width.
        #expect(center.layoutKey.wingWidth == 30)
    }

    /// Swipes reach the top activity; popups reach the handler.
    @Test func swipesAndPopups() {
        // An empty center.
        let center = ActivityCenter()
        // Swipes received.
        var swipes: [IslandSwipe] = []
        // An activity that takes swipes.
        center.set(makeActivity("music", .nowPlaying, onSwipe: { swipes.append($0) }))
        // Swipe left.
        center.handleSwipe(.left)
        // It arrived.
        #expect(swipes == [.left])
        // Popups received.
        var popups: [String] = []
        // The app's handler.
        center.popupHandler = { popups.append($0.title) }
        // Post one.
        center.post(IslandPopup(systemImage: "music.note", title: "Next song"))
        // It arrived.
        #expect(popups == ["Next song"])
    }

    /// A feature's activities are removed when it hides them or stops.
    @Test func contextCleanup() throws {
        // Shared services.
        let settings = SettingsStore(defaults: try makeTestDefaults())
        // The center under test.
        let center = ActivityCenter()
        // A context like the registry builds.
        let context = FeatureContext(
            featureID: "test", settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry(),
            activities: center)
        // Post an activity.
        context.showActivity(makeActivity("test.one", .nowPlaying))
        // Posting it again updates without a second token.
        context.showActivity(makeActivity("test.one", .nowPlaying, wing: 40))
        // One registration in the ledger.
        #expect(context.resources.count(of: .registration) == 1)
        // It shows.
        #expect(context.isShowingActivity(id: "test.one"))
        // Hide it.
        context.hideActivity(id: "test.one")
        // Gone from the island.
        #expect(center.activities.isEmpty)
        // And from the ledger.
        #expect(context.resources.count(of: .registration) == 0)
        // Post another and stop the feature.
        context.showActivity(makeActivity("test.two", .download))
        // Stopping releases everything.
        context.resources.releaseAll()
        // Gone.
        #expect(center.activities.isEmpty)
        // And not tracked.
        #expect(!context.isShowingActivity(id: "test.two"))
    }

    /// Tab requests reach the displays, and a file drop target goes away when its feature stops.
    @Test func tabRequestsAndFileDrops() throws {
        // Shared services.
        let settings = SettingsStore(defaults: try makeTestDefaults())
        // The center under test.
        let center = ActivityCenter()
        // Requests seen by the "displays".
        var opened: [String] = []
        // Listen like the coordinator does.
        center.openTabHandler = { opened.append($0) }
        // A context like the registry builds.
        let context = FeatureContext(
            featureID: "test", settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry(),
            activities: center)
        // Ask for a tab.
        context.openTab("shelf")
        // Forwarded.
        #expect(opened == ["shelf"])
        // Files dropped so far.
        var dropped: [URL] = []
        // Take files.
        context.setFileDropTarget(IslandFileDropTarget(tabID: "shelf") { dropped += $0 })
        // Installed.
        #expect(center.fileDropTarget?.tabID == "shelf")
        // Deliver one.
        center.fileDropTarget?.accept([URL(fileURLWithPath: "/tmp/a")])
        // Received.
        #expect(dropped.count == 1)
        // Stopping removes it.
        context.resources.releaseAll()
        // Gone.
        #expect(center.fileDropTarget == nil)
    }

    /// A held peek doesn't open after the hover delay; a click still opens.
    @Test func heldPeekWaitsForClick() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Hovering shows an activity's details.
        fixture.island.holdsPeek = { true }
        // The pointer arrives.
        fixture.island.pointerMoved(inside: true)
        // It peeks.
        #expect(fixture.island.state == .peek)
        // No countdown to opening.
        #expect(fixture.scheduler.pendingDelays.isEmpty)
        // Clicks go to the hover view's buttons, not to the island.
        #expect(!fixture.island.handleClick(count: 1))
        // With double-click to open on, one click on the view doesn't open it.
        fixture.settings[BehaviorSettings.doubleClickToOpen] = true
        // A single click.
        fixture.island.openFromHoverView(clickCount: 1)
        // Still peeking.
        #expect(fixture.island.state == .peek)
        // The view opens the island for a double-click outside its buttons.
        fixture.island.openFromHoverView(clickCount: 2)
        // Open.
        #expect(fixture.island.state == .open)
    }

    /// A held peek whose activity goes away counts down like any peek, or closes with
    /// hover-to-open off.
    @Test func heldPeekReleasedWhenActivityLeaves() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Hovering shows an activity's details.
        var held = true
        // Asked on every check.
        fixture.island.holdsPeek = { held }
        // The pointer arrives.
        fixture.island.pointerMoved(inside: true)
        // Held: no countdown.
        #expect(fixture.scheduler.pendingDelays.isEmpty)
        // The activity goes away.
        held = false
        // The layout change that follows.
        fixture.island.releasePeekIfNoLongerHeld()
        // Now it counts down to opening.
        #expect(fixture.scheduler.pendingDelays.count == 1)
        // A second island with hover-to-open off.
        let quiet = try IslandFixture()
        // Off.
        quiet.settings[CoreSettings.openOnHover] = false
        // Held at first.
        var quietHeld = true
        // Asked on every check.
        quiet.island.holdsPeek = { quietHeld }
        // The pointer arrives.
        quiet.island.pointerMoved(inside: true)
        // Peeking.
        #expect(quiet.island.state == .peek)
        // The activity goes away.
        quietHeld = false
        // The layout change that follows.
        quiet.island.releasePeekIfNoLongerHeld()
        // Back to resting.
        #expect(quiet.island.state == .closed)
    }

    /// Hovering still shows an activity's details when hover-to-open is off.
    @Test func heldPeekWithHoverOpenOff() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Hover-to-open off.
        fixture.settings[CoreSettings.openOnHover] = false
        // Hovering shows an activity's details.
        fixture.island.holdsPeek = { true }
        // The pointer arrives.
        fixture.island.pointerMoved(inside: true)
        // It peeks anyway.
        #expect(fixture.island.state == .peek)
        // Without details it wouldn't.
        fixture.island.holdsPeek = { false }
        // Leave and come back.
        fixture.island.pointerMoved(inside: false)
        // Closed again.
        #expect(fixture.island.state == .closed)
        // Return.
        fixture.island.pointerMoved(inside: true)
        // Stays closed.
        #expect(fixture.island.state == .closed)
    }

    /// The hover view widens and deepens the peek, and rounds it like a popup.
    @Test func expandedPeekLayout() {
        // The 14" MacBook Pro notch.
        let geometry = NotchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
            notchRect: CGRect(x: 790, y: 1131, width: 220, height: 38), hasHardwareNotch: true)
        // A plain layout.
        let plain = IslandLayout(geometry: geometry)
        // One with a hover view.
        let expanded = IslandLayout(geometry: geometry, expandedPeek: CGSize(width: 400, height: 70))
        // The plain peek just grows a little.
        #expect(plain.bodySize(for: .peek) == CGSize(width: 240, height: 44))
        // The hover view's width, and the notch row plus its height.
        #expect(expanded.bodySize(for: .peek) == CGSize(width: 400, height: 108))
        // Rounder than the plain peek.
        #expect(expanded.bottomRadius(for: .peek) > plain.bottomRadius(for: .peek))
        // The closed size doesn't change.
        #expect(expanded.bodySize(for: .closed) == plain.bodySize(for: .closed))
    }

    /// A strip under the notch row makes the closed island taller, and only the top activity's
    /// strip counts.
    @Test func stripBelowTheNotch() {
        // The 14" MacBook Pro notch.
        let geometry = NotchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
            notchRect: CGRect(x: 790, y: 1131, width: 220, height: 38), hasHardwareNotch: true)
        // A plain layout.
        let plain = IslandLayout(geometry: geometry)
        // One with a 22-point strip.
        let strip = IslandLayout(geometry: geometry, activityBelowHeight: 22)
        // The notch row plus the strip.
        #expect(strip.bodySize(for: .closed).height == plain.bodySize(for: .closed).height + 22)
        // No wider.
        #expect(strip.bodySize(for: .closed).width == plain.bodySize(for: .closed).width)
        // A strip without a view is no strip.
        let empty = LiveActivity(
            id: "a", priority: .nowPlaying, leading: { Color.red }, trailing: { Color.red },
            minimal: { Color.red }, belowHeight: 22)
        // Nothing to make room for.
        #expect(empty.belowHeight == 0)
        // The center reports the top activity's strip.
        let center = ActivityCenter()
        // One with a strip.
        center.set(
            LiveActivity(
                id: "b", priority: .nowPlaying, leading: { Color.red }, trailing: { Color.red },
                minimal: { Color.red }, belowHeight: 22, below: { @MainActor in AnyView(Color.white) }))
        // Its height.
        #expect(center.layoutKey.belowHeight == 22)
        // A higher-ranked activity without one takes over.
        center.set(makeActivity("c", .timerEnding))
        // No strip.
        #expect(center.layoutKey.belowHeight == 0)
    }
}
