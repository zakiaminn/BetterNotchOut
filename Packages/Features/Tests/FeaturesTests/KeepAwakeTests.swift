// Foundation provides Date and UserDefaults.
import Foundation
// IOKit's power management API lists assertions.
import IOKit.pwr_mgt
// NotchKit provides the context and registries.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import KeepAwake

/// Counts holds instead of keeping the Mac awake.
@MainActor
final class CountingHolder: AwakeHolding {
    /// One fake hold.
    final class Hold: AwakeHold {
        /// Whether it was released.
        private(set) var released = false
        /// Marks it released.
        func release() {
            // Released.
            released = true
        }
    }

    /// Every hold made, in order.
    private(set) var holds: [Hold] = []
    /// The display choice of the last hold.
    private(set) var lastDisplayOn: Bool?

    /// Makes a fake hold.
    /// - Parameters:
    ///   - displayOn: Recorded.
    ///   - reason: Ignored.
    func hold(displayOn: Bool, reason: String) -> (any AwakeHold)? {
        // A new hold.
        let hold = Hold()
        // Remember it.
        holds.append(hold)
        // And the display choice.
        lastDisplayOn = displayOn
        // Hand it back.
        return hold
    }

    /// Holds not yet released.
    var liveCount: Int {
        // Count unreleased ones.
        holds.filter { !$0.released }.count
    }
}

/// Tests for Keep Awake (TIME-07): every assertion is released when turned off, when its time
/// ends and when the feature stops.
@MainActor
@Suite("Keep Awake")
struct KeepAwakeTests {
    /// Turning on holds once; turning off, or on again, releases the old hold.
    @Test func releasesOnToggle() {
        // A counting holder.
        let holder = CountingHolder()
        // The controller.
        let controller = KeepAwakeController(holder: holder)
        // On until turned off.
        controller.turnOn(.indefinitely)
        // One live hold, no end.
        #expect(holder.liveCount == 1 && controller.isOn && controller.endsAt == nil)
        // On again for an hour replaces it.
        controller.turnOn(.duration(.seconds(3600)))
        // Still exactly one live hold.
        #expect(holder.liveCount == 1 && holder.holds.count == 2)
        // Off.
        controller.toggle(.indefinitely)
        // Nothing held.
        #expect(holder.liveCount == 0 && !controller.isOn && !controller.isHolding)
    }

    /// A short span ends by itself and releases its hold.
    @Test func releasesWhenTimeEnds() async throws {
        // A counting holder.
        let holder = CountingHolder()
        // The controller.
        let controller = KeepAwakeController(holder: holder)
        // On for 150 ms.
        controller.turnOn(.duration(.milliseconds(150)))
        // Held.
        #expect(holder.liveCount == 1)
        // Wait past the end (the alarm runs late when the machine is busy).
        await BreakRemindersTests.waitUntil { holder.liveCount == 0 }
        // Released by itself.
        #expect(holder.liveCount == 0 && !controller.isOn)
    }

    /// "Until 5 PM" ends at that time; the display choice is passed on.
    @Test func untilTimeAndDisplayChoice() {
        // A counting holder.
        let holder = CountingHolder()
        // The controller.
        let controller = KeepAwakeController(holder: holder)
        // System only.
        controller.displayOn = false
        // A fixed now.
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // Until two hours later.
        controller.turnOn(.until(now.addingTimeInterval(7200)), now: now)
        // The end is that time, and the display may sleep.
        #expect(controller.endsAt == now.addingTimeInterval(7200) && holder.lastDisplayOn == false)
        // Clean up.
        controller.turnOff()
    }

    /// The "Until" menu lists the next whole hours.
    @Test func nextWholeHours() throws {
        // A fixed calendar.
        var calendar = Calendar(identifier: .gregorian)
        // UTC.
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        // 14:37 UTC.
        let now = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 14, minute: 37)))
        // The next three hours.
        let hours = AwakeSpan.nextWholeHours(after: now, count: 3, calendar: calendar)
        // 15:00, 16:00 and 17:00.
        #expect(hours.map { calendar.component(.hour, from: $0) } == [15, 16, 17])
    }

    /// Stopping the feature (switching it off or quitting) releases a hold that's on.
    @Test func featureStopReleases() async throws {
        // A counting holder.
        let holder = CountingHolder()
        // The context.
        let context = FeatureContext(
            featureID: KeepAwakeFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry())
        // The feature.
        let feature = KeepAwakeFeature(context: context, controller: KeepAwakeController(holder: holder))
        // Start.
        try await feature.start()
        // Turn on.
        feature.toggle()
        // Held.
        #expect(holder.liveCount == 1)
        // Stop the feature.
        await feature.stop()
        // Released, and nothing left in the ledger.
        #expect(holder.liveCount == 0 && context.resources.isEmpty)
    }

    /// A real IOKit assertion is created and fully released: afterwards this process holds none.
    @Test func realAssertionIsReleased() throws {
        // Take a real one (system sleep only, so the screen isn't affected).
        let assertion = try #require(PowerAssertion.make(displayOn: false, reason: "BetterNotchOut test"))
        // It shows up for this process.
        #expect(Self.assertionCount() >= 1)
        // Release it.
        assertion.release()
        // Releasing twice is harmless.
        assertion.release()
        // None left.
        #expect(Self.assertionCount() == 0)
    }

    /// How many power assertions this process holds, from IOKit's per-process list.
    static func assertionCount() -> Int {
        // Filled in by IOKit: process ID → array of assertion dictionaries.
        var unmanaged: Unmanaged<CFDictionary>?
        // Ask for every process's assertions.
        guard IOPMCopyAssertionsByProcess(&unmanaged) == kIOReturnSuccess,
            let byProcess = unmanaged?.takeRetainedValue() as? [NSNumber: [[String: Any]]]
        else { return 0 }
        // Ours only.
        return byProcess[NSNumber(value: ProcessInfo.processInfo.processIdentifier)]?.count ?? 0
    }
}
