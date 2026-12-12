// Foundation provides basic types.
import Foundation
// IOKit's power management API holds the Mac awake.
import IOKit.pwr_mgt

/// Something that keeps the Mac awake while it exists, and stops when released.
@MainActor
protocol AwakeHold: AnyObject {
    /// Lets the Mac sleep again. Safe to call twice.
    func release()
}

/// Makes holds; the real one talks to IOKit, tests count them.
@MainActor
protocol AwakeHolding {
    /// Keeps the Mac awake until the returned hold is released; nil if macOS refused.
    /// - Parameters:
    ///   - displayOn: Keep the display on too, or only prevent system sleep.
    ///   - reason: Shown by `pmset -g assertions`.
    func hold(displayOn: Bool, reason: String) -> (any AwakeHold)?
}

/// An IOPMAssertion: the same mechanism `caffeinate` uses (TIME-07). macOS also drops it if the
/// app quits or crashes, so the Mac is never left held awake by a dead process.
@MainActor
final class PowerAssertion: AwakeHold {
    /// The assertion's ID, or 0 once released.
    private(set) var id: IOPMAssertionID

    /// Wraps an assertion that was created.
    /// - Parameter id: Its ID.
    private init(id: IOPMAssertionID) {
        // Keep it.
        self.id = id
    }

    /// Creates an assertion.
    /// - Parameters:
    ///   - displayOn: Keep the display on too.
    ///   - reason: The reason macOS shows.
    static func make(displayOn: Bool, reason: String) -> PowerAssertion? {
        // Preventing display sleep also prevents idle system sleep.
        let type =
            displayOn ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep
        // Filled in by IOKit.
        var id = IOPMAssertionID(0)
        // Ask for it.
        let result = IOPMAssertionCreateWithName(
            type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &id)
        // Only a success gives a hold.
        return result == kIOReturnSuccess ? PowerAssertion(id: id) : nil
    }

    /// Releases the assertion. Safe to call twice.
    func release() {
        // Already released: nothing to do.
        guard id != 0 else { return }
        // Let the Mac sleep again.
        IOPMAssertionRelease(id)
        // Mark it released.
        id = 0
    }
}

/// Makes real IOKit assertions.
struct IOKitAwakeHolder: AwakeHolding {
    /// Creates an assertion.
    /// - Parameters:
    ///   - displayOn: Keep the display on too.
    ///   - reason: The reason macOS shows.
    func hold(displayOn: Bool, reason: String) -> (any AwakeHold)? {
        // Forward to IOKit.
        PowerAssertion.make(displayOn: displayOn, reason: reason)
    }
}
