// AppKit provides NSEvent's global monitors.
import AppKit
// KeyboardShortcuts provides a temporary Esc hotkey that needs no permission.
import KeyboardShortcuts

/// Watches for Esc and for clicks outside the island, only while it's open.
///
/// Injected into `IslandController` so tests can drive it without real input.
@MainActor
public protocol IslandInputMonitoring: AnyObject {
    /// Starts watching. Called when the island opens.
    /// - Parameters:
    ///   - onEscape: Called when Esc is pressed.
    ///   - onClickOutside: Called when the user clicks in another app.
    func start(onEscape: @escaping @MainActor () -> Void, onClickOutside: @escaping @MainActor () -> Void)
    /// Stops watching. Called when the island closes.
    func stop()
}

/// The real monitor.
///
/// - Esc: registered as a system hotkey only while open. It needs no Accessibility or Input
///   Monitoring permission and doesn't make our panel key, so a hover-opened island never steals
///   typing from the front app. While open, Esc goes to the island.
/// - Clicks outside: an `NSEvent` global monitor for mouse-down. Global mouse monitors need no
///   permission and only see events going to *other* apps, which is exactly "outside".
///
/// Nothing is installed while the island is closed, so this costs nothing at idle.
@MainActor
public final class SystemIslandInputMonitor: IslandInputMonitoring {
    /// The task listening to the Esc hotkey; cancelling it unregisters the hotkey.
    private var escapeTask: Task<Void, Never>?
    /// The global mouse monitor token.
    private var clickMonitor: Any?

    /// Creates an idle monitor.
    public init() {}

    /// Registers the Esc hotkey and the outside-click monitor.
    public func start(onEscape: @escaping @MainActor () -> Void, onClickOutside: @escaping @MainActor () -> Void) {
        // Never install twice.
        stop()
        // Esc with no modifiers.
        let escape = KeyboardShortcuts.Shortcut(.escape)
        // Listen to its events; the hotkey is registered while this loop runs.
        escapeTask = Task { @MainActor in
            // Each key-down closes the island.
            for await event in KeyboardShortcuts.events(for: escape) where event == .keyDown {
                // Report Esc.
                onEscape()
            }
        }
        // Watch mouse-downs that go to other apps.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            _ in
            // Global monitors call back on the main thread.
            MainActor.assumeIsolated {
                // Report the outside click.
                onClickOutside()
            }
        }
    }

    /// Unregisters the hotkey and removes the mouse monitor.
    public func stop() {
        // Ending the loop unregisters the Esc hotkey.
        escapeTask?.cancel()
        // Forget the task.
        escapeTask = nil
        // Remove the mouse monitor if installed.
        if let clickMonitor {
            // Hand the token back to AppKit.
            NSEvent.removeMonitor(clickMonitor)
        }
        // Forget the token.
        clickMonitor = nil
    }
}
