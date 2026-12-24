// AppKit provides the modifier flags.
import AppKit
// NotchKit provides the context.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// SystemBridge provides the window and capture doubles.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import WindowSwitcher

/// A switcher that's never on screen and answers when the test says.
@MainActor
private final class FakePresenter: SwitcherPresenting {
    /// A laptop's.
    let screenSize = CGSize(width: 1512, height: 870)
    /// The modifiers it waits for, while shown.
    var held: NSEvent.ModifierFlags?
    /// Sends input, while shown.
    var input: (@MainActor (SwitcherInput) -> Void)?
    /// Act as if the keys were let go before it appeared.
    var releasesAtOnce = false

    /// Remembers what it was shown with.
    func show(
        _ model: SwitcherModel, held: NSEvent.ModifierFlags, input: @escaping @MainActor (SwitcherInput) -> Void
    ) {
        // The keys.
        self.held = held
        // The receiver.
        self.input = input
        // Let go already.
        if releasesAtOnce { input(.released) }
    }

    /// Forgets.
    func hide() {
        // No keys.
        held = nil
        // No receiver.
        input = nil
    }
}

/// The window switcher: layout, keys, and switching between windows that exist only here.
@MainActor
@Suite("Window switcher")
struct WindowSwitcherTests {
    /// Two apps.
    private static let apps = [OtherApp(processID: 70, name: "Editor"), OtherApp(processID: 71, name: "Browser")]
    /// Four windows, front to back, one in the Dock.
    private static let windows = [
        ControlledWindow(
            id: 1, processID: 70, title: "Notes", frame: CGRect(x: 0, y: 40, width: 900, height: 700), windowNumber: 101
        ),
        ControlledWindow(
            id: 2, processID: 71, title: "News", frame: CGRect(x: 50, y: 40, width: 900, height: 700), windowNumber: 102
        ),
        ControlledWindow(
            id: 3, processID: 70, frame: CGRect(x: 90, y: 40, width: 900, height: 700), windowNumber: 103),
        ControlledWindow(
            id: 4, processID: 71, title: "Mail", frame: CGRect(x: 0, y: 0, width: 900, height: 700), isMinimized: true),
    ]

    /// Everything a test needs.
    private struct Rig {
        /// The feature.
        let feature: WindowSwitcherFeature
        /// Its context.
        let context: FeatureContext
        /// The windows.
        let windows: MemoryWindowController
        /// The panel.
        let presenter: FakePresenter
        /// The popups.
        let popups: PopupRecorder
    }

    /// A started feature.
    /// - Parameters:
    ///   - granted: Whether Accessibility is granted.
    ///   - recording: Whether Screen Recording is.
    private func makeRig(granted: Bool = true, recording: Bool = false) async throws -> Rig {
        // The windows.
        let windows = MemoryWindowController(windows: Self.windows)
        // The panel.
        let presenter = FakePresenter()
        // The popups.
        let popups = PopupRecorder()
        // A one-pixel picture.
        let bitmap = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        // Its image.
        let picture = try #require(bitmap?.makeImage())
        // Permissions.
        let permissions = await TestPermissions(granted: granted ? [.accessibility] : []).center(
            knowing: [.accessibility])
        // The context.
        let context = FeatureContext(
            featureID: WindowSwitcherFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: permissions, tabs: TabRegistry(), activities: popups.center())
        // The feature.
        let feature = WindowSwitcherFeature(
            context: context,
            environment: WindowSwitcherEnvironment(
                windows: windows,
                capturer: MemoryScreenCapturer(
                    allowed: recording, areaImage: { _ in picture }, windowImage: { _ in picture }),
                apps: { Self.apps }, frontApp: { Self.apps.first }, presenter: { presenter }, refresh: .seconds(60)))
        // Started.
        try await feature.start()
        // Ready.
        return Rig(feature: feature, context: context, windows: windows, presenter: presenter, popups: popups)
    }

    /// One press and letting go switches to the previous window, like ⌘Tab does for apps.
    @Test func quickSwitch() async throws {
        // Ready.
        let rig = try await makeRig()
        // ⌥Tab.
        rig.feature.press(.allApps)
        // Listed.
        await rig.feature.loading?.value
        // Every window, with the second one selected.
        #expect(rig.feature.model.items.map(\.id) == [1, 2, 3, 4] && rig.feature.model.selected?.id == 2)
        // It waits for ⌥.
        #expect(rig.presenter.held == [.option])
        // A window without a title is called by its app's name.
        #expect(rig.feature.model.items[2].title == "Editor")
        // Let go.
        rig.presenter.input?(.released)
        // Switched.
        await rig.feature.switching?.value
        // To the second window.
        #expect(rig.windows.focused == [2] && !rig.feature.isShown && rig.feature.model.items.isEmpty)
        // Stopped.
        await rig.feature.stop()
        // Nothing left.
        #expect(rig.context.resources.isEmpty)
    }

    /// Letting go before the list is ready still switches, also after several presses.
    @Test func fastFingers() async throws {
        // Ready.
        let rig = try await makeRig()
        // The keys are up by the time it appears.
        rig.presenter.releasesAtOnce = true
        // Three quick presses.
        rig.feature.press(.allApps)
        // Again.
        rig.feature.press(.allApps)
        // And again.
        rig.feature.press(.allApps)
        // Listed.
        await rig.feature.loading?.value
        // Switched.
        await rig.feature.switching?.value
        // Three on: the one in the Dock.
        #expect(rig.windows.focused == [4] && !rig.feature.isShown)
        // Out of the Dock.
        #expect(rig.windows.windows.first?.isMinimized == false)
        // Stopped.
        await rig.feature.stop()
    }

    /// Arrow keys, clicks, Esc, and the front app's own list.
    @Test func navigation() async throws {
        // Ready, without the Dock's windows.
        let rig = try await makeRig()
        // Off.
        rig.context.settings[WindowSwitcherSettings.minimized] = false
        // ⌥`.
        rig.feature.press(.currentApp)
        // Listed.
        await rig.feature.loading?.value
        // Only the editor's.
        #expect(rig.feature.model.items.map(\.id) == [1, 3])
        // Esc.
        rig.presenter.input?(.cancel)
        // Nothing happened.
        #expect(!rig.feature.isShown && rig.windows.focused.isEmpty)
        // Every window.
        rig.feature.press(.allApps)
        // Listed.
        await rig.feature.loading?.value
        // Three.
        #expect(rig.feature.model.items.count == 3)
        // Back twice wraps around.
        rig.presenter.input?(.previous)
        // And again.
        rig.presenter.input?(.previous)
        // The last.
        #expect(rig.feature.model.selected?.id == 3)
        // Clicked the first.
        rig.presenter.input?(.choose(1))
        // Switched.
        await rig.feature.switching?.value
        // To it.
        #expect(rig.windows.focused == [1])
        // Stopped.
        await rig.feature.stop()
    }

    /// Pictures only with Screen Recording, and gone once it closes.
    @Test func previews() async throws {
        // Without it.
        let plain = try await makeRig()
        // Opened.
        plain.feature.press(.allApps)
        // Listed.
        await plain.feature.loading?.value
        // No pictures are even tried.
        #expect(plain.feature.pictures == nil)
        // Stopped.
        await plain.feature.stop()
        // With it.
        let rig = try await makeRig(recording: true)
        // Opened.
        rig.feature.press(.allApps)
        // Listed.
        await rig.feature.loading?.value
        // Taken soon after.
        for _ in 0..<200 where rig.feature.model.pictures.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        // One per window on screen.
        #expect(rig.feature.model.pictures.keys.sorted() == [101, 102, 103])
        // Closed.
        rig.presenter.input?(.cancel)
        // Not kept.
        #expect(rig.feature.model.pictures.isEmpty && rig.feature.pictures == nil)
        // Stopped.
        await rig.feature.stop()
    }

    /// Without Accessibility the user is told instead of seeing an empty panel.
    @Test func needsAccessibility() async throws {
        // Not granted.
        let rig = try await makeRig(granted: false)
        // Tried.
        rig.feature.press(.allApps)
        // Told.
        #expect(rig.popups.popups.count == 1 && rig.feature.loading == nil && rig.feature.scope == nil)
        // Stopped.
        await rig.feature.stop()
    }

    /// The panel always fits the screen, and its tiles shrink before the list scrolls.
    @Test func layoutFits() {
        // A laptop.
        let screen = CGSize(width: 1512, height: 870)
        // Three windows at full size in one row.
        let few = SwitcherLayout(count: 3, screen: screen)
        // One row.
        #expect(few.columns == 3 && few.rows == 1 && few.tile == SwitcherLayout.fullTile)
        // Any number fits.
        for count in [1, 7, 20, 45, 120] {
            // Laid out.
            let layout = SwitcherLayout(count: count, screen: screen)
            // On the screen.
            #expect(layout.size.width <= screen.width && layout.size.height <= screen.height)
            // Room for every window.
            #expect(layout.columns * layout.rows >= count)
        }
        // Many windows get smaller tiles.
        #expect(SwitcherLayout(count: 45, screen: screen).tile.width < SwitcherLayout.fullTile.width)
    }

    /// Keys.
    @Test func keys() {
        // Tab and ⇧Tab.
        #expect(SwitcherKeys.input(keyCode: 48, shift: false) == .next)
        // Backwards.
        #expect(SwitcherKeys.input(keyCode: 48, shift: true) == .previous)
        // Down, Return, Esc.
        #expect(SwitcherKeys.input(keyCode: 125, shift: false) == .row(1))
        // Return.
        #expect(SwitcherKeys.input(keyCode: 36, shift: false) == .commit)
        // Esc.
        #expect(SwitcherKeys.input(keyCode: 53, shift: false) == .cancel)
        // A letter does nothing.
        #expect(SwitcherKeys.input(keyCode: 0, shift: false) == nil)
    }
}
