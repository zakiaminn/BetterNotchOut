// CoreGraphics provides the window list and display bounds.
import CoreGraphics
// Foundation provides NSDictionary and NSNumber bridging for the window list.
import Foundation
// IOKit provides power assertions, which tell us which apps are playing video.
import IOKit.pwr_mgt

/// Window-server and power queries the island uses to decide whether to step aside (BEH-03).
///
/// `CGWindowListCopyWindowInfo` asks the window server for every window, which can take a while
/// on a busy Mac, so these run on this actor's executor and never on the main thread (PRD rule 3).
/// Only public API is used; window titles aren't read, so no Screen Recording permission is needed.
public actor WindowListBridge {
    /// The shared instance.
    public static let shared = WindowListBridge()

    /// Creates the bridge.
    public init() {}

    /// For each display that has a full-screen window in front, the process that owns it.
    ///
    /// A window counts as full screen when it sits on the normal window layer and covers its
    /// display's whole bounds, menu bar area included, which only full-screen windows do.
    /// - Parameters:
    ///   - displays: The displays to check.
    ///   - ignoringPID: Our own process, whose windows never count.
    /// - Returns: Display ID → owning process ID.
    public func fullScreenOwners(displays: [CGDirectDisplayID], ignoringPID: pid_t) -> [CGDirectDisplayID: pid_t] {
        // Visible windows only, without the desktop picture and icons.
        guard
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return [:] }
        // Each display's bounds in the window list's coordinates (top-left origin).
        let bounds = displays.map { ($0, CGDisplayBounds($0)) }
        // The answer so far.
        var owners: [CGDirectDisplayID: pid_t] = [:]
        // Walk windows front to back.
        for window in list {
            // Normal app windows live on layer 0.
            guard (window[kCGWindowLayer as String] as? Int) == 0 else { continue }
            // Who owns it.
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, pid != ignoringPID else { continue }
            // Its frame, stored as a dictionary.
            guard let frameInfo = window[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: frameInfo as CFDictionary)
            else { continue }
            // Find a display it exactly covers that has no answer yet.
            for (display, displayBounds) in bounds where owners[display] == nil {
                // Within a point either way, to absorb rounding.
                if frame.insetBy(dx: -1, dy: -1).contains(displayBounds)
                    && displayBounds.insetBy(dx: -1, dy: -1).contains(frame)
                {
                    // That display is full screen, owned by this process.
                    owners[display] = pid
                }
            }
        }
        // Hand back the map.
        return owners
    }

    /// Processes that are keeping the display awake, which video players do while playing.
    public func processesPreventingDisplaySleep() -> Set<pid_t> {
        // The assertions grouped by owning process.
        var unmanaged: Unmanaged<CFDictionary>?
        // Ask power management; failure means we can't tell.
        guard IOPMCopyAssertionsByProcess(&unmanaged) == kIOReturnSuccess,
            let byProcess = unmanaged?.takeRetainedValue() as? [NSNumber: [[String: Any]]]
        else { return [] }
        // The assertion types that keep the display on.
        let displayTypes: Set<String> = ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"]
        // Keep processes holding at least one of them.
        let pids = byProcess.compactMap { pid, assertions -> pid_t? in
            // Look for a display assertion.
            let keepsDisplayOn = assertions.contains { assertion in
                // The assertion's type string.
                (assertion["AssertType"] as? String).map(displayTypes.contains) ?? false
            }
            // Keep the process if it does.
            return keepsDisplayOn ? pid.int32Value : nil
        }
        // As a set.
        return Set(pids)
    }
}
