// CoreGraphics provides the window list and display bounds.
import CoreGraphics
// Foundation provides NSDictionary and NSNumber bridging for the window list.
import Foundation
// IOKit provides power assertions, which tell us which apps are playing video.
import IOKit.pwr_mgt

/// Window-server and power queries the island uses to decide whether to step aside (BEH-03).
///
/// `CGWindowListCopyWindowInfo` asks the window server for every window, which can take a while
/// on a busy Mac, so these run on this actor's executor and never on the main thread.
/// Only public API is used; window titles aren't read, so no Screen Recording permission is needed.
public actor WindowListBridge {
    /// The shared instance.
    public static let shared = WindowListBridge()

    /// Creates the bridge.
    public init() {}

    /// For each display that has a full-screen app in front, the process that owns it.
    ///
    /// When the caller already knows which displays show a full-screen Space (from SkyLight), the
    /// owner is the frontmost normal window covering most of that display; on a notched Mac that
    /// window stops below the camera housing. Without that knowledge, a display counts as full
    /// screen only when a normal window covers its whole bounds, menu bar area included.
    /// - Parameters:
    ///   - displays: The displays to check.
    ///   - knownFullScreen: Displays known to show a full-screen Space, or nil if unknown.
    ///   - ignoringPID: Our own process, whose windows never count.
    /// - Returns: Display ID → owning process ID (0 when a known full-screen display shows no
    ///   window we can attribute).
    public func fullScreenOwners(
        displays: [CGDirectDisplayID], knownFullScreen: Set<CGDirectDisplayID>?, ignoringPID: pid_t
    ) -> [CGDirectDisplayID: pid_t] {
        // Nothing known to be full screen: no need to read the window list.
        if let knownFullScreen, knownFullScreen.isEmpty { return [:] }
        // Visible windows only, without the desktop picture and icons.
        guard
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return [:] }
        // Normal app windows that aren't ours, front to back, as (owner, frame).
        let windows: [(pid: pid_t, frame: CGRect)] = list.compactMap { window in
            // Normal app windows live on layer 0.
            guard (window[kCGWindowLayer as String] as? Int) == 0 else { return nil }
            // Who owns it.
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, pid != ignoringPID else { return nil }
            // Its frame, stored as a dictionary.
            guard let frameInfo = window[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: frameInfo as CFDictionary)
            else { return nil }
            // Keep it.
            return (pid, frame)
        }
        // Hand the matching to the pure helper.
        return Self.owners(
            windows: windows, displays: displays.map { ($0, CGDisplayBounds($0)) }, knownFullScreen: knownFullScreen)
    }

    /// Matches windows to full-screen displays. Pure, so it's unit-tested.
    /// - Parameters:
    ///   - windows: Normal windows front to back, with their owners.
    ///   - displays: Each display with its bounds (window-list coordinates).
    ///   - knownFullScreen: Displays known to be full screen, or nil to judge by bounds.
    static func owners(
        windows: [(pid: pid_t, frame: CGRect)], displays: [(id: CGDirectDisplayID, bounds: CGRect)],
        knownFullScreen: Set<CGDirectDisplayID>?
    ) -> [CGDirectDisplayID: pid_t] {
        // The answer so far.
        var owners: [CGDirectDisplayID: pid_t] = [:]
        // Each display in turn.
        for (display, bounds) in displays {
            // With SkyLight's answer, only the displays it named.
            if let knownFullScreen {
                // Not full screen.
                guard knownFullScreen.contains(display) else { continue }
                // The frontmost window covering at least half of it, or 0 if none.
                let owner = windows.first { window in
                    // The part of the window on this display.
                    let overlap = window.frame.intersection(bounds)
                    // At least half the display's area.
                    return !overlap.isNull && overlap.width * overlap.height >= bounds.width * bounds.height / 2
                }
                // Record it.
                owners[display] = owner?.pid ?? 0
            } else {
                // Without it, a window that exactly covers the display, within a point either way.
                let owner = windows.first { window in
                    // Covers the display.
                    window.frame.insetBy(dx: -1, dy: -1).contains(bounds)
                        // And no more than it.
                        && bounds.insetBy(dx: -1, dy: -1).contains(window.frame)
                }
                // Record it when found.
                if let owner { owners[display] = owner.pid }
            }
        }
        // Hand back the map.
        return owners
    }

    /// The topmost ordinary window whose title bar is on a display.
    /// - Parameters:
    ///   - bounds: The display's frame, measured from the top left corner of the main display.
    ///   - ignoringPID: A process whose windows don't count; pass the app's own.
    /// - Returns: The window's number and frame, measured the same way.
    public func topWindow(in bounds: CGRect, ignoringPID: pid_t) -> (id: CGWindowID, frame: CGRect)? {
        // From front to back.
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        // The first one that fits.
        for window in list as? [[String: Any]] ?? [] {
            // Ordinary windows of other apps, on this display.
            guard let found = Self.ordinary(window), found.pid != ignoringPID,
                bounds.contains(CGPoint(x: found.frame.midX, y: found.frame.minY))
            else { continue }
            // Here it is.
            return (found.id, found.frame)
        }
        // None.
        return nil
    }

    /// Where a window is now.
    /// - Parameter id: The window's number.
    /// - Returns: Its frame, or nil if it's gone or can't be seen.
    public func frame(of id: CGWindowID) -> CGRect? {
        // Only this one, so it's cheap.
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]]
        // It's still there, and on the screen.
        guard let window = list?.first, window[kCGWindowIsOnscreen as String] as? Bool == true else { return nil }
        // Its frame.
        return Self.ordinary(window)?.frame
    }

    /// Reads an entry of the window list, if it's an ordinary window of some size.
    /// - Parameter window: The entry.
    static func ordinary(_ window: [String: Any]) -> (id: CGWindowID, pid: pid_t, frame: CGRect)? {
        // The normal level, visible, with a number and an owner.
        guard window[kCGWindowLayer as String] as? Int == 0,
            (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.5,
            let id = window[kCGWindowNumber as String] as? CGWindowID,
            let pid = window[kCGWindowOwnerPID as String] as? pid_t,
            let bounds = window[kCGWindowBounds as String] as? NSDictionary,
            let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary), frame.width >= 200,
            frame.height >= 100
        else { return nil }
        // All of it.
        return (id, pid, frame)
    }

    /// Whether a process shows a window on any screen, whatever its level.
    /// - Parameter processID: The process.
    public func isShowingWindow(processID: pid_t) -> Bool {
        // Every window on screen, with public keys only.
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        // One of the process's that can be seen.
        return (list as? [[String: Any]] ?? []).contains { Self.isVisible($0, processID: processID) }
    }

    /// Whether a window belongs to a process and can be seen. Pure, so it's unit-tested.
    /// - Parameters:
    ///   - window: The window, as the window server describes it.
    ///   - processID: The process.
    static func isVisible(_ window: [String: Any], processID: pid_t) -> Bool {
        // The process's.
        guard window[kCGWindowOwnerPID as String] as? pid_t == processID else { return false }
        // Faded out windows stay in the list.
        guard (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.05 else { return false }
        // Its place.
        guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
            let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
        else { return false }
        // Helper windows are a few points large.
        return frame.width >= 40 && frame.height >= 40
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
