// CoreGraphics provides frames.
import CoreGraphics
// NotchKit provides the commands.
import NotchKit
// SystemBridge provides the doubles.
import SystemBridge
// Swift Testing.
import Testing

// The features under test.
@testable import LockButton
// Hiding icons.
@testable import MenuBarIcons
// Finding icons.
@testable import NotchIcons

/// Whether a made-up pointer is in the menu bar.
@MainActor
final class PointerFlag {
    /// Elsewhere, until a test says otherwise.
    var isInMenuBar = false
}

/// Menu bar icons hidden, shown, moved and found, and the lock button.
@MainActor
struct MenuBarTests {
    /// Makes the hiding feature with everything in memory.
    /// - Parameters:
    ///   - harness: Its services.
    ///   - dividers: The arrow and lines.
    ///   - icons: The icons.
    ///   - pointer: The pointer.
    private func feature(
        _ harness: FeatureHarness, _ dividers: MemoryDividers, icons: MemoryMenuBarIcons = MemoryMenuBarIcons([]),
        pointer: PointerFlag = PointerFlag()
    ) -> MenuBarIconsFeature {
        // Process 7 is the one app that runs.
        MenuBarIconsFeature(
            context: harness.context, dividers: dividers, icons: icons, isPointerInMenuBar: { pointer.isInMenuBar },
            processes: { $0.contains("x.app") ? [7] : [] })
    }

    /// Everything shows at first; icons hide after a while, but never under the pointer.
    @Test func hidesAfterAWhile() async throws {
        // Fresh services.
        let harness = FeatureHarness(MenuBarIconsFeature.id)
        // Quick.
        harness.settings[MenuBarIconsSettings.hidesAfter] = 0.05
        // In memory.
        let (dividers, pointer) = (MemoryDividers(), PointerFlag())
        // Up there.
        pointer.isInMenuBar = true
        // The feature.
        let feature = feature(harness, dividers, pointer: pointer)
        // Started.
        try await feature.start()
        // Nothing hidden yet.
        #expect(dividers.isInstalled && dividers.reveal == .shown)
        // Several ticks later.
        try await Task.sleep(for: .milliseconds(200))
        // Still showing: the pointer is there.
        #expect(dividers.reveal == .shown)
        // It left.
        pointer.isInMenuBar = false
        // Hidden.
        #expect(await harness.eventually { dividers.reveal == .hidden })
        // Nothing ticks while hidden.
        #expect(harness.context.resources.count(of: .timer) == 0)
        // Never again by itself.
        harness.settings[MenuBarIconsSettings.hidesAfter] = 0
        // The command shows them.
        await harness.commands.run(id: "menuBarIcons.toggle")
        // Shown, without a clock.
        #expect(dividers.reveal == .shown && harness.context.resources.count(of: .timer) == 0)
        // Stopped.
        await feature.stop()
        // Everything is out of the menu bar.
        #expect(!dividers.isInstalled && harness.context.resources.isEmpty)
    }

    /// ⌥ shows the always-hidden icons, hovering shows the others, and the arrow never hides itself.
    @Test func clicksAndHovers() async throws {
        // Fresh services.
        let harness = FeatureHarness(MenuBarIconsFeature.id)
        // No clock.
        harness.settings[MenuBarIconsSettings.hidesAfter] = 0
        // In memory.
        let (dividers, pointer) = (MemoryDividers(), PointerFlag())
        // The feature.
        let feature = feature(harness, dividers, pointer: pointer)
        // Started.
        try await feature.start()
        // A click hides.
        dividers.onClick?(false)
        // Hidden.
        #expect(dividers.reveal == .hidden)
        // ⌥ without a second line is a plain click.
        dividers.onClick?(true)
        // Shown.
        #expect(dividers.reveal == .shown)
        // With one.
        harness.settings[MenuBarIconsSettings.hasAlwaysHidden] = true
        // It's there.
        #expect(dividers.hasAlwaysHidden)
        // Now everything.
        dividers.onClick?(true)
        // Everything.
        #expect(dividers.reveal == .everything)
        // Hidden again.
        dividers.onClick?(false)
        // Hovering does nothing unless it's wanted.
        dividers.onHover?()
        // Wanted.
        harness.settings[MenuBarIconsSettings.revealsOnHover] = true
        // On the arrow.
        pointer.isInMenuBar = true
        // Hovering.
        dividers.onHover?()
        // Shown after a moment.
        #expect(await harness.eventually { dividers.reveal == .shown })
        // The line was dragged to the wrong side.
        dividers.isInOrder = false
        // A click.
        dividers.onClick?(false)
        // Still showing, with a hint.
        #expect(dividers.reveal == .shown && harness.said.count == 1)
        // Stopped.
        await feature.stop()
    }

    /// Only the listed apps' icons that are left of the arrow move, and only when asked.
    @Test func movesListedApps() async throws {
        // One left of the arrow, one right of it, and somebody else's.
        let left = MenuBarIcon(
            processID: 7, index: 0, title: "Left", frame: CGRect(x: 800, y: 0, width: 24, height: 24))
        // Already fine.
        let right = MenuBarIcon(
            processID: 7, index: 1, title: "Right", frame: CGRect(x: 1100, y: 0, width: 24, height: 24))
        // Not listed.
        let other = MenuBarIcon(processID: 8, index: 0, title: "", frame: CGRect(x: 700, y: 0, width: 24, height: 24))
        // In memory.
        let icons = MemoryMenuBarIcons([left, right, other])
        // Fresh services.
        let harness = FeatureHarness(MenuBarIconsFeature.id)
        // No clock.
        harness.settings[MenuBarIconsSettings.hidesAfter] = 0
        // The feature.
        let feature = feature(harness, MemoryDividers(), icons: icons)
        // Started.
        try await feature.start()
        // Nothing to move without a list.
        #expect(await !harness.commands.run(id: "menuBarIcons.move"))
        // Listed.
        harness.settings[MenuBarIconsSettings.alwaysShown] = ["x.app"]
        // Nothing moved by itself.
        #expect(await icons.moves.isEmpty)
        // Asked.
        await harness.commands.run(id: "menuBarIcons.move")
        // Just right of the arrow; the double doesn't really move it, so it's tried once.
        #expect(await harness.eventually { await icons.moves == ["7:0": 1026] })
        // Stopped.
        await feature.stop()
    }

    /// Icons under the notch and off the screen are listed; the click closes the island first.
    @Test func findsCoveredIcons() async throws {
        // Visible right of the notch, and on a second screen.
        let visible: [ClosedRange<CGFloat>] = [850...1512, 1512...3432]
        /// An icon at a place.
        /// - Parameters:
        ///   - index: Its place among the app's icons.
        ///   - x: Where it starts.
        ///   - title: Its name.
        func icon(_ index: Int, _ x: CGFloat, _ title: String) -> MenuBarIcon {
            // As high as the menu bar.
            MenuBarIcon(processID: 7, index: index, title: title, frame: CGRect(x: x, y: 0, width: 30, height: 24))
        }
        // Off the screen, under the notch, half under it, and visible on either screen.
        let icons = MemoryMenuBarIcons([
            icon(0, -40, ""), icon(1, 700, "App"), icon(2, 835, "Sync"), icon(3, 900, "Seen"), icon(4, 2000, "Seen"),
        ])
        // Accessibility is granted at first.
        let answers = TestPermissions(granted: [.accessibility])
        // The center that asks.
        let permissions = await answers.center(knowing: [.accessibility])
        // Fresh services.
        let harness = FeatureHarness(NotchIconsFeature.id, permissions: permissions)
        // The feature.
        let feature = NotchIconsFeature(
            context: harness.context, bridge: icons, owners: { [IconOwner(processID: 7, name: "App")] },
            visible: { visible })
        // Started: nobody looked.
        try await feature.start()
        // Not yet, but it may.
        #expect(feature.model.icons == nil && feature.model.isAllowed)
        // The tab opens.
        await feature.refresh()
        // Three are covered; a name that adds nothing isn't repeated.
        #expect(feature.model.icons?.map(\.title) == ["App", "App", "App – Sync"])
        // All of them.
        harness.settings[NotchIconsSettings.showsAll] = true
        // Again.
        await feature.refresh()
        // Five.
        #expect(feature.model.icons?.count == 5)
        // Click one.
        feature.press(try #require(feature.model.icons?[2]))
        // Clicked.
        #expect(await harness.eventually { await icons.pressed == ["7:2"] })
        // Accessibility is taken away.
        answers.set(.accessibility, granted: false)
        // Noticed.
        await permissions.refresh()
        // The tab says so instead of claiming every icon is visible.
        #expect(!feature.model.isAllowed && feature.model.icons == nil)
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(harness.context.resources.isEmpty)
    }

    /// Click locks, hold turns the display off, and a macOS that refuses is said.
    @Test func locks() async throws {
        // Fresh services.
        let harness = FeatureHarness(LockButtonFeature.id)
        // A lock that counts.
        let screen = MemoryScreenLock()
        // The feature.
        let feature = LockButtonFeature(context: harness.context, screen: screen)
        // Started.
        try await feature.start()
        // The button.
        let button = try #require(harness.buttons.buttons.first { $0.id == "lock" })
        // It has a hold.
        #expect(button.holdAction != nil)
        // Lock.
        await harness.commands.run(id: "lockButton.lock")
        // And the display.
        await harness.commands.run(id: "lockButton.sleepDisplay")
        // Once each.
        #expect(await harness.eventually { await (screen.locks, screen.sleeps) == (1, 1) })
        // Nothing to say.
        #expect(harness.said.isEmpty)
        // Stopped.
        await feature.stop()
        // One that doesn't work.
        let broken = LockButtonFeature(context: harness.context, screen: MemoryScreenLock(works: false))
        // Started.
        try await broken.start()
        // Lock.
        await harness.commands.run(id: "lockButton.lock")
        // Said.
        #expect(await harness.eventually { harness.said == ["Couldn't lock the screen"] })
        // Stopped.
        await broken.stop()
    }
}
