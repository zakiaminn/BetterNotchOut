// CoreGraphics provides event types.
import CoreGraphics
// Foundation provides UserDefaults.
import Foundation
// Settings that leave no files behind.
import NotchTestSupport
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// os provides a lock for counting on other threads.
import os

// The module under test.
@testable import NotchKit

/// Tests for the one shared event tap.
@MainActor
@Suite("Event tap")
struct EventTapTests {
    /// A center that never installs a real tap and reports no missing permission.
    func makeCenter(missing: EventTapCenter.TapFailure? = nil) -> EventTapCenter {
        // A private center.
        let center = EventTapCenter()
        // Tests don't install taps.
        center.installsTaps = false
        // A fixed permission answer.
        center.permissionCheck = { _ in missing }
        // Ready.
        return center
    }

    /// The tap is wanted only while someone subscribes, and stays listen-only unless a subscriber
    /// filters.
    @Test func tapFollowsSubscribers() {
        // A test center.
        let center = makeCenter()
        // Nobody: no tap.
        #expect(center.wanted == nil)
        // A listener for keys.
        let keys = center.subscribe(.keys) { _ in .pass }
        // A listen-only key tap.
        #expect(center.wanted == TapConfiguration(mask: .keys, filters: false))
        // A listener for clicks widens the mask.
        let clicks = center.subscribe(.clicks) { _ in .pass }
        // Keys and clicks, still listen-only.
        #expect(center.wanted == TapConfiguration(mask: TapEventMask.keys.union(.clicks), filters: false))
        // A filter makes the tap active.
        let filter = center.subscribe(.allKeys, mode: .filter) { _ in .swallow }
        // Filtering now.
        #expect(center.wanted?.filters == true)
        // The filter leaves: listen-only again.
        filter.cancel()
        // Back to listen-only.
        #expect(center.wanted?.filters == false)
        // Everyone leaves.
        keys.cancel()
        // The last one.
        clicks.cancel()
        // No tap at all.
        #expect(center.wanted == nil && !center.isInstalled)
    }

    /// A missing permission is reported instead of prompting.
    @Test func reportsMissingPermission() {
        // Input Monitoring missing.
        let center = makeCenter(missing: .needsInputMonitoring)
        // Subscribe to keys.
        let subscription = center.subscribe(.keys) { _ in .pass }
        // Reported, not installed.
        #expect(center.failure == .needsInputMonitoring && !center.isInstalled)
        // Leaving clears it.
        subscription.cancel()
        // No failure without a tap.
        #expect(center.failure == nil)
    }

    /// Events go only to subscribers that asked for their kind; only filters can swallow.
    @Test func dispatchesByKindAndMode() {
        // A dispatcher.
        let dispatcher = TapDispatcher()
        // Counts per subscriber, touched from this thread only here.
        let counts = OSAllocatedUnfairLock(initialState: (keys: 0, clicks: 0))
        // A key listener that tries to swallow (it can't).
        dispatcher.add(
            UUID(),
            .init(mask: .keys, mode: .listen) { _ in
                // Count it.
                counts.withLock { $0.keys += 1 }
                // Ignored: listeners can't swallow.
                return .swallow
            })
        // A click listener.
        dispatcher.add(
            UUID(),
            .init(mask: .clicks, mode: .listen) { _ in
                // Count it.
                counts.withLock { $0.clicks += 1 }
                // Pass.
                return .pass
            })
        // A key press passes despite the listener's answer.
        #expect(dispatcher.dispatch(TapEvent(type: .keyDown, keyCode: 0)) == .pass)
        // A click.
        #expect(dispatcher.dispatch(TapEvent(type: .leftMouseDown)) == .pass)
        // A move nobody wants.
        #expect(dispatcher.dispatch(TapEvent(type: .mouseMoved, deltaX: 3)) == .pass)
        // One each.
        #expect(counts.withLock { $0 } == (keys: 1, clicks: 1))
        // Add a filter that swallows keys.
        dispatcher.add(UUID(), .init(mask: .allKeys, mode: .filter) { _ in .swallow })
        // Now keys are swallowed.
        #expect(dispatcher.dispatch(TapEvent(type: .keyDown)) == .swallow)
        // Clicks still pass.
        #expect(dispatcher.dispatch(TapEvent(type: .leftMouseDown)) == .pass)
    }

    /// The masks match CGEventMask bits.
    @Test func masks() {
        // keyDown is type 10, keyUp 11.
        #expect(TapEventMask.keys.rawValue == (1 << 10 | 1 << 11))
        // Keyboard detection.
        #expect(TapEventMask.allKeys.includesKeyboard && !TapEventMask.clicks.includesKeyboard)
        // Tap-disabled notices (beyond bit 63) are never matched.
        #expect(!TapEventMask(rawValue: .max).contains(.tapDisabledByTimeout))
    }

    /// A feature's subscription is a ledger entry of kind event tap, released on stop.
    @Test func featureSubscriptionIsTracked() {
        // A test center.
        let center = makeCenter()
        // A context.
        let context = FeatureContext(
            featureID: "tapTest",
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry())
        // Listen for keys.
        context.listen(to: .keys, center: center) { _ in .pass }
        // One event tap held, and a tap wanted.
        #expect(context.resources.count(of: .eventTap) == 1 && center.wanted != nil)
        // The feature stops.
        context.resources.releaseAll()
        // No tap wanted any more.
        #expect(center.wanted == nil)
    }
}
