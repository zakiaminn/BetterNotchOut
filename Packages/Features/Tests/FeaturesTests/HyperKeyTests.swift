// CoreGraphics provides event types and flags.
import CoreGraphics
// Foundation provides UserDefaults.
import Foundation
// NotchKit provides the context and tap center.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// SystemBridge provides the remapping and typing doubles.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import HyperKey

/// The Hyper key: modifiers while held, Escape when tapped, and Caps Lock always put back. The
/// keyboard is never really remapped.
@MainActor
@Suite("Hyper key", .serialized)
struct HyperKeyTests {
    /// The four modifiers.
    private static let hyper: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]

    /// A key event.
    /// - Parameters:
    ///   - code: The key.
    ///   - isDown: Down or up.
    private static func key(_ code: Int64, _ isDown: Bool) -> TapEvent {
        // Only what matters here.
        TapEvent(type: isDown ? .keyDown : .keyUp, keyCode: code)
    }

    /// Held it adds modifiers, tapped it's Escape, and a missed release doesn't stick.
    @Test func watcher() {
        // Whether the key is really down.
        let isDown = Flag(true)
        // A watcher.
        let watcher = HyperWatcher(isDown: { isDown.value })
        // The key itself.
        let hyper = HyperWatcher.hyperKeyCode
        // Typing without it is left alone.
        #expect(watcher.record(Self.key(0, true), at: 1).decision == .pass)
        // Down: swallowed.
        #expect(watcher.record(Self.key(hyper, true), at: 2).decision == .swallow)
        // Another key gets the modifiers, down and up.
        #expect(watcher.record(Self.key(0, true), at: 2.1).decision == .addFlags(Self.hyper))
        // Up.
        #expect(watcher.record(Self.key(0, false), at: 2.15).decision == .addFlags(Self.hyper))
        // Let go: it was used, so it isn't a tap.
        #expect(watcher.record(Self.key(hyper, false), at: 2.2) == (.swallow, false))
        // Down and up alone.
        _ = watcher.record(Self.key(hyper, true), at: 3)
        // A tap.
        #expect(watcher.record(Self.key(hyper, false), at: 3.1) == (.swallow, true))
        // Held for long, with repeats.
        _ = watcher.record(Self.key(hyper, true), at: 4)
        // A repeat doesn't start over.
        _ = watcher.record(Self.key(hyper, true), at: 4.5)
        // Thought better of it.
        #expect(watcher.record(Self.key(hyper, false), at: 4.6) == (.swallow, false))
        // Down, and its release goes to a password field.
        _ = watcher.record(Self.key(hyper, true), at: 5)
        // Really up.
        isDown.value = false
        // Typing is just typing.
        #expect(watcher.record(Self.key(0, true), at: 6).decision == .pass)
        // Escape turned off, and no ⇧.
        watcher.setRules(HyperRules(flags: [.maskControl], tapIsEscape: false))
        // Down.
        _ = watcher.record(Self.key(hyper, true), at: 7)
        // Up.
        #expect(watcher.record(Self.key(hyper, false), at: 7.1) == (.swallow, false))
    }

    /// Everything a test needs.
    @MainActor
    private final class Setup {
        /// Remembers instead of remapping.
        let remapper: MemoryKeyRemapper
        /// Remembers instead of typing.
        let keys = MemoryKeyTyper()
        /// The tap.
        let tap = EventTapCenter.detached()
        /// The permissions.
        let permissions: TestPermissions
        /// Its own status: the running feature's is shared with every other test.
        let status = HyperKeyStatus()
        /// Whether the tap runs.
        var isListening = true

        /// Creates a setup.
        /// - Parameters:
        ///   - works: Whether remapping works.
        ///   - granted: Whether Accessibility is granted.
        init(works: Bool = true, granted: Bool = true) {
            // The double.
            remapper = MemoryKeyRemapper(works: works)
            // The answer.
            permissions = TestPermissions(granted: granted ? [.accessibility] : [])
        }

        /// A started feature.
        func start() async throws -> (HyperKeyFeature, FeatureContext) {
            // Settings of its own.
            let context = FeatureContext(
                featureID: HyperKeyFeature.id,
                settings: SettingsStore(defaults: MemoryDefaults()),
                permissions: await permissions.center(knowing: [.accessibility]), tabs: TabRegistry(),
                activities: ActivityCenter())
            // The feature.
            let feature = HyperKeyFeature(
                context: context,
                environment: HyperKeyEnvironment(
                    remapper: remapper, keys: keys, tapCenter: tap, isListening: { [unowned self] in isListening },
                    isDown: { true }, pause: .zero, status: status))
            // Started.
            try await feature.start()
            // Turned on, if allowed.
            await feature.work?.value
            // Ready.
            return (feature, context)
        }
    }

    /// Caps Lock is remapped while it runs, and back when the screen locks, the permission goes or
    /// the feature stops.
    @Test func remapsAndRestores() async throws {
        // Allowed.
        let setup = Setup()
        // Started.
        let (feature, context) = try await setup.start()
        // On, and filtering keys.
        #expect(await setup.remapper.isActive && setup.tap.wanted?.filters == true)
        // Shown in Settings.
        #expect(setup.status.state == .on)
        // Tapped.
        setup.tap.deliver(Self.key(HyperWatcher.hyperKeyCode, true))
        // Alone.
        #expect(setup.tap.deliver(Self.key(HyperWatcher.hyperKeyCode, false)) == .swallow)
        // Posted from another task.
        for _ in 0..<500 where setup.keys.pressed.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
        // Escape.
        #expect(setup.keys.pressed == [HyperKeyFeature.escape])
        // Locked.
        feature.lockChanged(true)
        // Done.
        await feature.work?.value
        // Back to normal, and not listening.
        #expect(await !setup.remapper.isActive && setup.tap.wanted == nil)
        // Unlocked.
        feature.lockChanged(false)
        // Done.
        await feature.work?.value
        // On again.
        #expect(await setup.remapper.isActive)
        // Permission taken away.
        setup.permissions.set(.accessibility, granted: false)
        // Noticed.
        await context.permissions.refresh()
        // Done.
        await feature.work?.value
        // Off.
        #expect(await !setup.remapper.isActive && setup.status.state == .off)
        // Given back.
        setup.permissions.set(.accessibility, granted: true)
        // Noticed.
        await context.permissions.refresh()
        // Stopped right away, while it may still be turning on.
        await feature.stop()
        // Off, with nothing left.
        #expect(await !setup.remapper.isActive && context.resources.isEmpty && setup.tap.wanted == nil)
    }

    /// Without the permission, a running tap or a working tool, Caps Lock is left alone.
    @Test func leavesCapsLockAlone() async throws {
        // Not allowed.
        let denied = Setup(granted: false)
        // Started.
        let (first, _) = try await denied.start()
        // Never tried.
        #expect(await denied.remapper.begins == 0 && denied.tap.wanted == nil)
        // Stopped.
        await first.stop()
        // A tap that never comes up.
        let deaf = Setup()
        // Not running.
        deaf.isListening = false
        // Started.
        let (second, _) = try await deaf.start()
        // Never remapped, and the user is told.
        #expect(await deaf.remapper.begins == 0 && deaf.status.state == .refused)
        // Stopped.
        await second.stop()
        // A tool that refuses.
        let refused = Setup(works: false)
        // Started.
        let (third, _) = try await refused.start()
        // Tried once; not listening for a key that isn't there.
        #expect(await refused.remapper.begins == 1 && refused.tap.wanted == nil)
        // Stopped.
        await third.stop()
    }
}

/// A yes or no shared between threads.
private final class Flag: @unchecked Sendable {
    /// Guards the value.
    private let lock = NSLock()
    /// The value.
    private var stored: Bool

    /// Creates a flag.
    /// - Parameter value: Its value.
    init(_ value: Bool) {
        // Kept.
        stored = value
    }

    /// The value, from any thread.
    var value: Bool {
        // Read under the lock.
        get { lock.withLock { stored } }
        // Set under the lock.
        set { lock.withLock { stored = newValue } }
    }
}
