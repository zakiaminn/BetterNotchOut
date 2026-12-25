// CoreGraphics provides CGRect.
import CoreGraphics
// Foundation provides Date and Locale.
import Foundation
// NotchUI provides the motion system.
import NotchUI
// SwiftUI provides AnyView for test tabs.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// A tab with no content, for arrangement and navigation tests.
/// - Parameters:
///   - id: The tab's ID.
///   - order: Its default position.
///   - height: Its preferred height in dynamic mode.
@MainActor
func makeTab(_ id: String, order: Int = 0, height: CGFloat? = nil) -> IslandTab {
    // A tab named after its ID.
    IslandTab(id: id, title: id, systemImage: "circle", order: order, preferredHeight: height) {
        // Empty content.
        AnyView(EmptyView())
    }
}

/// Tests for M1's island behavior: pinning, hiding, tab keys, gestures and modes.
@MainActor
@Suite("Island behavior (M1)")
struct IslandBehaviorTests {
    /// A pinned panel ignores clicks outside and the countdowns; closing unpins it (BEH-08).
    @Test func pinningKeepsThePanelOpen() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Open it with a click.
        fixture.island.send(.click)
        // Pin it.
        fixture.island.setPinned(true)
        // No countdown is left.
        #expect(fixture.scheduler.pendingDelays.isEmpty)
        // The pointer passes over and leaves.
        fixture.island.pointerMoved(inside: true)
        // And leaves.
        fixture.island.pointerMoved(inside: false)
        // Still no countdown.
        #expect(fixture.scheduler.pendingDelays.isEmpty)
        // A click elsewhere.
        fixture.input.clickOutside()
        // Still open.
        #expect(fixture.island.state == .open)
        // Esc closes on purpose.
        fixture.input.pressEscape()
        // Closed and unpinned.
        #expect(fixture.island.state == .closed && !fixture.island.isPinned)
    }

    /// Only an open panel can be pinned.
    @Test func closedIslandCannotBePinned() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Try.
        fixture.island.setPinned(true)
        // Refused.
        #expect(!fixture.island.isPinned)
    }

    /// Notifications-only mode ignores hovering and clicks, but the shortcut still opens (LOOK-11).
    @Test func notificationsOnlyIgnoresHoverAndClicks() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Turn the mode on.
        fixture.settings[AppearanceSettings.notificationsOnly] = true
        // Hover.
        fixture.island.pointerMoved(inside: true)
        // Still closed, no hover countdown.
        #expect(fixture.island.state == .closed && fixture.scheduler.pendingDelays.isEmpty)
        // Click.
        #expect(!fixture.island.handleClick(count: 1))
        // Still closed.
        #expect(fixture.island.state == .closed)
        // A swipe down doesn't open it either.
        #expect(!fixture.island.handleSwipe(.down, inHeader: true))
        // Popups still show.
        fixture.island.showPopup(IslandPopup(systemImage: "bell", title: "Hi"))
        // Shown.
        #expect(fixture.island.presentation == .popup)
        // The shortcut works.
        fixture.island.send(.toggle)
        // Open.
        #expect(fixture.island.state == .open)
    }

    /// With double-click on, a single click is swallowed and a double-click opens.
    @Test func doubleClickToOpen() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Turn it on.
        fixture.settings[BehaviorSettings.doubleClickToOpen] = true
        // One click: used, but nothing happens.
        #expect(fixture.island.handleClick(count: 1))
        // Still closed.
        #expect(fixture.island.state == .closed)
        // Two clicks: open.
        #expect(fixture.island.handleClick(count: 2))
        // Open.
        #expect(fixture.island.state == .open)
        // Clicks inside the open panel go to its buttons.
        #expect(!fixture.island.handleClick(count: 1))
    }

    /// Swipes open, close and change tabs; the switch turns them off (BEH-07).
    @Test func swipes() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Three tabs to step through.
        fixture.island.navigableTabIDs = { ["a", "b", "c"] }
        // Down opens.
        #expect(fixture.island.handleSwipe(.down, inHeader: false))
        // Open.
        #expect(fixture.island.state == .open)
        // Sideways outside the header row is left to the content.
        #expect(!fixture.island.handleSwipe(.right, inHeader: false))
        // Sideways in the header changes tab.
        #expect(fixture.island.handleSwipe(.right, inHeader: true))
        // The first tab (nothing was selected).
        #expect(fixture.island.selectedTabID == "a")
        // Left wraps around.
        fixture.island.handleSwipe(.left, inHeader: true)
        // The last tab.
        #expect(fixture.island.selectedTabID == "c")
        // Up in the header closes.
        #expect(fixture.island.handleSwipe(.up, inHeader: true))
        // Closed.
        #expect(fixture.island.state == .closed)
        // Sideways over the closed island goes to its handler.
        var received: IslandSwipe?
        // Record it.
        fixture.island.onClosedSwipe = { received = $0 }
        // Swipe.
        fixture.island.handleSwipe(.left, inHeader: true)
        // Delivered.
        #expect(received == .left)
        // Turn swipes off.
        fixture.settings[BehaviorSettings.swipeGestures] = false
        // Ignored.
        #expect(!fixture.island.handleSwipe(.down, inHeader: true))
    }

    /// Hide reasons take the island away; the shortcut reveals it until it closes (BEH-03…06).
    @Test func hideReasonsAndReveal() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // A full-screen app comes forward.
        fixture.island.setHideReasons([.fullScreen])
        // Hidden.
        #expect(fixture.island.state == .hidden)
        // The shortcut reveals and opens it.
        fixture.island.send(.toggle)
        // Open.
        #expect(fixture.island.state == .open)
        // Closing hides it again because the reason still holds.
        fixture.island.send(.close)
        // Hidden.
        #expect(fixture.island.state == .hidden)
        // The reason goes away.
        fixture.island.setHideReasons([])
        // Back on screen.
        #expect(fixture.island.state == .closed)
    }

    /// Tab keys are registered only when the island was opened on purpose (CORE-07).
    @Test func tabKeysOnlyWhenOpenedOnPurpose() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Three tabs.
        fixture.island.navigableTabIDs = { ["a", "b", "c"] }
        // Open by hovering.
        fixture.island.pointerMoved(inside: true)
        // The hover delay passes.
        fixture.scheduler.fire(0.25)
        // Open, monitors on, tab keys off.
        #expect(fixture.island.state == .open && fixture.input.isRunning && !fixture.input.tabKeysActive)
        // Close.
        fixture.input.pressEscape()
        // Open with the shortcut.
        fixture.island.send(.toggle)
        // Tab keys on.
        #expect(fixture.input.tabKeysActive)
        // ⌘2.
        fixture.input.pressTabNumber(2)
        // The second tab.
        #expect(fixture.island.selectedTabID == "b")
        // ⌘9 is past the end and ignored.
        fixture.input.pressTabNumber(9)
        // Unchanged.
        #expect(fixture.island.selectedTabID == "b")
        // →.
        fixture.input.pressArrow(1)
        // The third tab.
        #expect(fixture.island.selectedTabID == "c")
    }

    /// A tab shortcut opens on its tab, switches when open elsewhere, and closes when showing it.
    @Test func openTabToggles() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Open on "b".
        fixture.island.openTab("b")
        // Open there.
        #expect(fixture.island.state == .open && fixture.island.selectedTabID == "b")
        // Another tab's shortcut switches.
        fixture.island.openTab("c")
        // Switched.
        #expect(fixture.island.state == .open && fixture.island.selectedTabID == "c")
        // The same shortcut again closes.
        fixture.island.openTab("c")
        // Closed.
        #expect(fixture.island.state == .closed)
    }

    /// Feature requests open on a tab and never close the island (FILE-01, CLIP-01).
    @Test func showTabNeverCloses() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Show "b".
        fixture.island.showTab("b")
        // Open there.
        #expect(fixture.island.state == .open && fixture.island.selectedTabID == "b")
        // Again: stays open.
        fixture.island.showTab("b")
        // Still open on "b".
        #expect(fixture.island.state == .open && fixture.island.selectedTabID == "b")
        // Another tab switches.
        fixture.island.showTab("c")
        // Switched.
        #expect(fixture.island.selectedTabID == "c")
    }

    /// The tab-on-open hook picks the tab when opening (CORE-06).
    @Test func tabOnOpenPicksTheTab() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Always open on "x".
        fixture.island.tabOnOpen = { "x" }
        // Open.
        fixture.island.send(.click)
        // On "x".
        #expect(fixture.island.selectedTabID == "x")
    }

    /// Picking a tab reports it, so it can be remembered.
    @Test func selectingReportsTheTab() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // What was reported.
        var reported: [String] = []
        // Record.
        fixture.island.onTabSelected = { reported.append($0) }
        // Pick one.
        fixture.island.selectTab("a")
        // Picking it again does nothing.
        fixture.island.selectTab("a")
        // Reported once.
        #expect(reported == ["a"])
    }
}

/// Tests for the default tab rule (CORE-06).
@MainActor
@Suite("Default tab")
struct DefaultTabTests {
    /// Services with three tabs and private settings.
    let services: IslandServices

    /// Builds the services.
    init() throws {
        // Private settings.
        let settings = SettingsStore(defaults: try makeTestDefaults())
        // The registry.
        let tabs = TabRegistry()
        // Three tabs.
        for (index, id) in ["a", "b", "c"].enumerated() {
            // Add.
            tabs.add(makeTab(id, order: index))
        }
        // Bundle.
        services = IslandServices(
            settings: settings, motion: MotionSystem(readSystemReduceMotion: { false }), tabs: tabs,
            buttons: HeaderButtonRegistry(), status: StatusRegistry(), actions: IslandActions(openSettings: { _ in }))
    }

    /// Activity first, then the chosen default, then the last used.
    @Test func order() {
        // Nothing set: no opinion.
        #expect(DisplayCoordinator.tabOnOpen(services: services, current: nil) == nil)
        // The island's own current tab.
        #expect(DisplayCoordinator.tabOnOpen(services: services, current: "b") == "b")
        // A remembered last tab after a restart.
        services.settings[TabSettings.lastUsedTab] = "c"
        // Used when the island has none.
        #expect(DisplayCoordinator.tabOnOpen(services: services, current: nil) == "c")
        // A chosen default wins over the last used.
        services.settings[TabSettings.defaultTab] = "a"
        // "a".
        #expect(DisplayCoordinator.tabOnOpen(services: services, current: "b") == "a")
        // An activity wins over the default.
        services.tabs.setActivityTab("c")
        // "c".
        #expect(DisplayCoordinator.tabOnOpen(services: services, current: "b") == "c")
        // Unless the user turned that off.
        services.settings[TabSettings.openOnActivity] = false
        // Back to the default.
        #expect(DisplayCoordinator.tabOnOpen(services: services, current: "b") == "a")
        // A default that no longer exists is ignored.
        services.settings[TabSettings.defaultTab] = "gone"
        // The island's own.
        #expect(DisplayCoordinator.tabOnOpen(services: services, current: "b") == "b")
    }

    /// Favorites, All Tools and the menu bar (CORE-07).
    @Test func arrangement() {
        // Everything is a favorite by default: no All Tools.
        let all = services.arrangement()
        // Three in the bar.
        #expect(all.bar.map(\.id) == ["a", "b", "c"] && !all.showsAllTools)
        // Move "b" to All Tools.
        services.setFavorite("b", false)
        // Two in the bar, "b" in All Tools, which takes the last navigation slot.
        let moved = services.arrangement()
        // Check.
        #expect(moved.bar.map(\.id) == ["a", "c"] && moved.allTools.map(\.id) == ["b"])
        // Navigation.
        #expect(moved.navigableIDs == ["a", "c", TabArrangement.allToolsID])
        // "c" to the menu bar: out of the island altogether.
        services.setInMenuBar("c", true)
        // Check.
        let menu = services.arrangement()
        // "c" is only in the menu bar.
        #expect(menu.menuBar.map(\.id) == ["c"] && !menu.ordered.contains { $0.id == "c" })
        // Everything back as a favorite in the island.
        services.setFavorite("b", true)
        // And out of the menu bar.
        services.setInMenuBar("c", false)
        // Two fit exactly in a bar of two... but three don't: one favorite plus All Tools.
        let tight = services.arrangement(barCapacity: 2)
        // Check.
        #expect(tight.bar.map(\.id) == ["a"] && tight.allTools.map(\.id) == ["b", "c"])
        // The user's order wins; unlisted tabs follow in their default order.
        services.settings[TabSettings.order] = ["b", "a"]
        // Check.
        #expect(services.arrangement().ordered.map(\.id) == ["b", "a", "c"])
    }

    /// The minimal layout limits the bar to its own list (LOOK-10).
    @Test func minimalLayoutLimitsTabs() {
        // Minimal on with only "b".
        services.settings[AppearanceSettings.minimalEnabled] = true
        // Only "b".
        services.settings[AppearanceSettings.minimalTabs] = ["b"]
        // The bar.
        let arrangement = services.arrangement()
        // "b" in the bar, the rest in All Tools.
        #expect(arrangement.bar.map(\.id) == ["b"] && arrangement.allTools.map(\.id) == ["a", "c"])
        // The minimal scale applies.
        #expect(services.minimalScale == 0.85)
    }

    /// The core adds Pin, Settings and Hide; the chosen list picks and orders them (CORE-08).
    @Test func headerButtons() {
        // The defaults: Pin and Settings.
        #expect(services.visibleHeaderButtons.map(\.id) == [HeaderButtonID.pin, HeaderButtonID.settings])
        // Reorder and add Hide.
        services.settings[TabSettings.headerButtons] = [HeaderButtonID.hide, HeaderButtonID.pin, "unknown"]
        // Unknown IDs are skipped.
        #expect(services.visibleHeaderButtons.map(\.id) == [HeaderButtonID.hide, HeaderButtonID.pin])
    }
}

/// Tests for M1 layout math.
@MainActor
@Suite("Layout (M1)")
struct LayoutM1Tests {
    /// A 14" MacBook Pro notch.
    let notched = NotchGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
        notchRect: CGRect(x: 790, y: 1131, width: 220, height: 38), hasHardwareNotch: true)
    /// An external display with a virtual notch.
    let external = NotchGeometry(
        screenFrame: CGRect(x: 1800, y: 0, width: 2560, height: 1440),
        notchRect: CGRect(x: 2982, y: 1415, width: 196, height: 25), hasHardwareNotch: false)

    /// A floating pill leaves a gap at the top of a notch-less display and has capsule ends.
    @Test func floatingPill() {
        // A pill on the external display.
        let layout = IslandLayout(geometry: external, style: .pill)
        // The gap.
        #expect(layout.topMargin == 4)
        // The closed body.
        let body = layout.bodySize(for: .closed)
        // Capsule ends.
        #expect(layout.bottomRadius(for: .closed) == body.height / 2)
        // No flares, so the shape is the body.
        #expect(layout.shapeSize(for: .closed) == body)
        // The window hangs below the gap.
        #expect(layout.windowFrame(for: .closed).maxY == external.screenFrame.maxY - 4)
        // On the notched display a pill touches the top edge.
        #expect(IslandLayout(geometry: notched, style: .pill).topMargin == 0)
    }

    /// Size and extra height change the closed pill (LOOK-02); wings widen it (CORE-10).
    @Test func sizeAndWings() {
        // The default.
        let base = IslandLayout(geometry: external, style: .pill).bodySize(for: .closed)
        // 140 % and 4 pt taller.
        let bigger = IslandLayout(geometry: external, style: .pill, closedScale: 1.4, closedExtraHeight: 4)
            .bodySize(for: .closed)
        // Wider and taller.
        #expect(bigger.width > base.width && bigger.height >= base.height + 4)
        // Wings of 30 pt each side.
        let winged = IslandLayout(geometry: notched, statusWingWidth: 30).bodySize(for: .closed)
        // 60 pt wider than the notch.
        #expect(winged.width == 280)
    }

    /// The panel follows the width and height settings, plus a tab row, within the screen.
    @Test func panelSize() {
        // 700 wide, 200 tall content, a 30 pt tab row.
        let layout = IslandLayout(geometry: notched, openWidth: 700, openContentHeight: 200, tabBarRowHeight: 30)
        // The body.
        let body = layout.bodySize(for: .open)
        // Width as set.
        #expect(body.width == 700)
        // The notch row, the tab row and the content.
        #expect(body.height == layout.notchRowHeight + 30 + 200)
        // Far too big is clamped to the screen.
        let huge = IslandLayout(geometry: notched, openWidth: 5000, openContentHeight: 5000).bodySize(for: .open)
        // Inside the display.
        #expect(huge.width <= 1800 - 16 && huge.height <= 1169 * 0.85 + 2)
    }

    /// How many tabs fit beside the notch or in a row (CORE-07).
    @Test func tabBarCapacity() {
        // A 580-wide panel on the notched display.
        let layout = IslandLayout(geometry: notched, openWidth: 580)
        // Beside the notch, icons only.
        let beside = TabBarGeometry(layout: layout, placement: .besideNotch, showLabels: false, scale: 1)
        // (580 - 36 - 244) / 2 = 150 pt per wing: four 30 pt buttons with gaps.
        #expect(beside.wingWidth == 150 && beside.capacity == 4)
        // In its own row there's room for many more.
        let row = TabBarGeometry(layout: layout, placement: .header, showLabels: false, scale: 1)
        // 544 pt.
        #expect(row.capacity == 16)
        // With names, fewer fit.
        #expect(TabBarGeometry(layout: layout, placement: .header, showLabels: true, scale: 1).capacity == 6)
    }

    /// Header buttons that don't fit beside the notch go into a menu, so none is behind the camera or on the tabs,
    /// whatever the notch, the panel's width and the layout's scale (CORE-08, LOOK-10).
    @Test func headerButtonsStayInTheirWing() {
        // A notch as wide as they come, a virtual one, the smallest panel and larger ones.
        for geometry in [notched, external] {
            // From the narrowest that the settings allow.
            for width in stride(from: AppearanceSettings.panelWidthRange.lowerBound, through: 900, by: 20) {
                // The usual layout and the minimal one.
                for scale in [1, 0.85] {
                    // The panel.
                    let layout = IslandLayout(geometry: geometry, openWidth: width * scale)
                    // Its header.
                    let header = TabBarGeometry(
                        layout: layout, placement: .besideNotch, showLabels: false, scale: scale)
                    // Any number of buttons.
                    for count in 0...16 {
                        // Those with a place of their own.
                        let shown = header.headerButtonsShown(of: count)
                        // And the menu's place, if there are others.
                        let places = CGFloat(shown < count ? shown + 1 : shown)
                        // As drawn.
                        let used =
                            places * TabBarGeometry.headerButtonWidth * scale
                            + max(0, places - 1) * TabBarGeometry.headerButtonSpacing
                        // Inside the wing.
                        #expect(used <= header.wingWidth, "\(count) buttons in \(width) pt at \(scale)")
                        // All of them while they fit, and always the first two.
                        #expect(shown == count || shown >= 2)
                    }
                }
            }
        }
    }

    /// Menu titles only count when they reach the island, shifted onto its display (BEH-02).
    @Test func menusOverlap() {
        // The resting island on the notched display.
        let island = CGRect(x: 790, y: 1131, width: 220, height: 38)
        // Short menus on the left.
        let short = [CGRect(x: 10, y: 0, width: 60, height: 24), CGRect(x: 80, y: 0, width: 60, height: 24)]
        // No overlap.
        #expect(
            !VisibilityMonitor.menusOverlap(
                short, screenFrame: notched.screenFrame, closedFrame: island, screens: [notched.screenFrame]))
        // A long menu bar reaching past x = 790.
        let long = short + [CGRect(x: 760, y: 0, width: 50, height: 24)]
        // Overlap.
        #expect(
            VisibilityMonitor.menusOverlap(
                long, screenFrame: notched.screenFrame, closedFrame: island, screens: [notched.screenFrame]))
        // The same titles reported on the external display, shifted onto the notched one.
        let shifted = long.map { $0.offsetBy(dx: 1800, dy: 0) }
        // Still overlaps once moved back.
        #expect(
            VisibilityMonitor.menusOverlap(
                shifted, screenFrame: notched.screenFrame, closedFrame: island,
                screens: [notched.screenFrame, external.screenFrame]))
    }

    /// Trackpad travel turns into one direction past the threshold (BEH-07).
    @Test func swipeDirection() {
        // Too short.
        #expect(IslandHostingView.direction(of: CGSize(width: 5, height: 10)) == nil)
        // Down.
        #expect(IslandHostingView.direction(of: CGSize(width: 5, height: 40)) == .down)
        // Up.
        #expect(IslandHostingView.direction(of: CGSize(width: 0, height: -40)) == .up)
        // Right wins when it's the larger axis.
        #expect(IslandHostingView.direction(of: CGSize(width: 50, height: 20)) == .right)
        // Left.
        #expect(IslandHostingView.direction(of: CGSize(width: -50, height: 0)) == .left)
    }

    /// The pill clock's formats (LOOK-05).
    @Test func clockFormats() {
        // 13:05 on Thursday 10 December 2026, UTC.
        var calendar = Calendar(identifier: .gregorian)
        // UTC, so the test doesn't depend on the machine's zone.
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        // The moment.
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 13, minute: 5)) ?? Date()
        // US English.
        let locale = Locale(identifier: "en_US")
        // Format in UTC.
        let format = { (cycle: ClockHourCycle, style: ClockDateStyle) in
            // Shift the date so the local rendering matches UTC.
            ClockFormat.string(
                for: date.addingTimeInterval(-Double(TimeZone.current.secondsFromGMT(for: date))), hourCycle: cycle,
                dateStyle: style, locale: locale)
        }
        // 12-hour time only.
        #expect(format(.twelve, .none).hasPrefix("1:05"))
        // 24-hour time only.
        #expect(format(.twentyFour, .none) == "13:05")
        // Weekday and day before the time.
        #expect(format(.twentyFour, .weekdayAndDay) == "Thu 10  13:05")
        // Month and day.
        #expect(format(.twentyFour, .monthAndDay) == "Dec 10  13:05")
    }

    /// Corner pieces sit in each corner of the area (LOOK-12).
    @Test func screenCorners() {
        // A display below a 38 pt strip.
        let area = CGRect(x: 0, y: 0, width: 1800, height: 1131)
        // Top left.
        #expect(ScreenCorner.topLeft.square(in: area, radius: 10) == CGRect(x: 0, y: 1121, width: 10, height: 10))
        // Bottom right.
        #expect(ScreenCorner.bottomRight.square(in: area, radius: 10) == CGRect(x: 1790, y: 0, width: 10, height: 10))
    }

    /// The highest priority item shows on each side (CORE-10).
    @Test func statusPriority() {
        // A registry.
        let status = StatusRegistry()
        // Nothing yet.
        #expect(!status.hasItems)
        // A low and a high priority item on the right.
        status.set(
            IslandStatusItem(id: "low", systemImage: "a", side: .trailing, priority: 0, accessibilityLabel: "low"))
        // The high one.
        status.set(
            IslandStatusItem(id: "high", systemImage: "b", side: .trailing, priority: 5, accessibilityLabel: "high"))
        // The high one shows.
        #expect(status.shown(on: .trailing)?.id == "high" && status.shown(on: .leading) == nil)
        // Removing it shows the other.
        status.remove(id: "high")
        // The low one.
        #expect(status.shown(on: .trailing)?.id == "low")
    }
}
