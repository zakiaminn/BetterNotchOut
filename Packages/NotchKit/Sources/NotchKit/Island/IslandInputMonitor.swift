// AppKit provides NSEvent's global monitors.
import AppKit
// KeyboardShortcuts provides temporary hotkeys that need no permission.
import KeyboardShortcuts

/// What the open island wants to hear about while it's open.
@MainActor
public struct IslandInputHandlers {
    /// Esc was pressed.
    public var onEscape: @MainActor () -> Void
    /// The user clicked in another app.
    public var onClickOutside: @MainActor () -> Void
    /// ⌘1…⌘9 was pressed (1-based); nil when tab keys aren't wanted (CORE-07).
    public var onTabNumber: (@MainActor (Int) -> Void)?
    /// ← (-1) or → (+1) was pressed; nil when tab keys aren't wanted (CORE-07).
    public var onArrow: (@MainActor (Int) -> Void)?

    /// ⌘K was pressed; nil when nothing wants it.
    public var onPalette: (@MainActor () -> Void)?

    /// Bundles the handlers.
    /// - Parameters:
    ///   - onEscape: Esc was pressed.
    ///   - onClickOutside: The user clicked elsewhere.
    ///   - onTabNumber: ⌘1…⌘9, or nil to leave those keys to the front app.
    ///   - onArrow: ← or →, or nil to leave those keys to the front app.
    ///   - onPalette: ⌘K, or nil to leave it to the front app.
    public init(
        onEscape: @escaping @MainActor () -> Void,
        onClickOutside: @escaping @MainActor () -> Void,
        onTabNumber: (@MainActor (Int) -> Void)? = nil,
        onArrow: (@MainActor (Int) -> Void)? = nil,
        onPalette: (@MainActor () -> Void)? = nil
    ) {
        // Store Esc.
        self.onEscape = onEscape
        // Store click outside.
        self.onClickOutside = onClickOutside
        // Store the tab numbers.
        self.onTabNumber = onTabNumber
        // Store the arrows.
        self.onArrow = onArrow
        // Store the palette handler.
        self.onPalette = onPalette
    }
}

/// Watches for Esc, clicks outside the island and tab keys, only while it's open.
///
/// Injected into `IslandController` so tests can drive it without real input.
@MainActor
public protocol IslandInputMonitoring: AnyObject {
    /// Starts watching. Called when the island opens.
    /// - Parameter handlers: What to call for each input.
    func start(_ handlers: IslandInputHandlers)
    /// Stops watching. Called when the island closes.
    func stop()
    /// Gives ← and → back, because a text field in the island needs them to move its cursor.
    func releaseArrows()
    /// Gives Esc, ⌘K and the arrows back, because a terminal in the island needs all of them.
    func releaseKeys()
}

/// Monitors that never take the arrows have nothing to give back.
extension IslandInputMonitoring {
    /// Nothing by default.
    public func releaseArrows() {}
    /// Nothing by default.
    public func releaseKeys() {}
}

/// The real monitor.
///
/// - Esc, ⌘1…⌘9 and ←/→: registered as system hotkeys only while open. They need no
///   Accessibility or Input Monitoring permission and don't make our panel key, so a hover-opened
///   island never steals typing from the front app. Tab keys are only registered when the island
///   was opened on purpose (click, shortcut, swipe), never by hovering past it.
/// - Clicks outside: an `NSEvent` global monitor for mouse-down. Global mouse monitors need no
///   permission and only see events going to *other* apps, which is exactly "outside".
///
/// Nothing is installed while the island is closed, so this costs nothing at idle.
@MainActor
public final class SystemIslandInputMonitor: IslandInputMonitoring {
    /// The tasks listening to hotkeys; cancelling one unregisters its hotkey.
    private var hotkeyTasks: [Task<Void, Never>] = []
    /// The two arrow tasks among them, so they can be given back while typing.
    private var arrowTasks: [Task<Void, Never>] = []
    /// The tasks for Esc and ⌘K among them, so they can be given back to a terminal.
    private var keyTasks: [Task<Void, Never>] = []
    /// The global mouse monitor token.
    private var clickMonitor: Any?

    /// The number keys for ⌘1…⌘9, in order.
    private static let numberKeys: [KeyboardShortcuts.Key] = [
        .one, .two, .three, .four, .five, .six, .seven, .eight, .nine,
    ]

    /// Creates an idle monitor.
    public init() {}

    /// Registers the hotkeys and the outside-click monitor.
    public func start(_ handlers: IslandInputHandlers) {
        // Never install twice.
        stop()
        // Esc with no modifiers closes.
        keyTasks.append(listen(to: KeyboardShortcuts.Shortcut(.escape), handlers.onEscape))
        // ⌘1…⌘9 pick tabs, when wanted.
        if let onTabNumber = handlers.onTabNumber {
            // One hotkey per digit.
            for (index, key) in Self.numberKeys.enumerated() {
                // 1-based tab number.
                let number = index + 1
                // ⌘ plus the digit.
                listen(to: KeyboardShortcuts.Shortcut(key, modifiers: [.command])) {
                    // Report the number.
                    onTabNumber(number)
                }
            }
        }
        // ← and → step through tabs, when wanted.
        if let onPalette = handlers.onPalette {
            // The palette's usual key.
            keyTasks.append(listen(to: KeyboardShortcuts.Shortcut(.k, modifiers: [.command]), onPalette))
        }
        // The arrows.
        if let onArrow = handlers.onArrow {
            // Left steps back.
            arrowTasks.append(listen(to: KeyboardShortcuts.Shortcut(.leftArrow)) { onArrow(-1) })
            // Right steps forward.
            arrowTasks.append(listen(to: KeyboardShortcuts.Shortcut(.rightArrow)) { onArrow(1) })
        }
        // The click-outside handler, captured for the monitor.
        let onClickOutside = handlers.onClickOutside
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

    /// Unregisters the hotkeys and removes the mouse monitor.
    public func stop() {
        // Ending each loop unregisters its hotkey.
        for task in hotkeyTasks {
            // Cancel the listener.
            task.cancel()
        }
        // Forget them.
        hotkeyTasks.removeAll()
        // The arrows were among them.
        arrowTasks.removeAll()
        // And these.
        keyTasks.removeAll()
        // Remove the mouse monitor if installed.
        if let clickMonitor {
            // Hand the token back to AppKit.
            NSEvent.removeMonitor(clickMonitor)
        }
        // Forget the token.
        clickMonitor = nil
    }

    /// Unregisters ← and → while the rest stay.
    public func releaseArrows() {
        // Ending a task unregisters its hotkey.
        for task in arrowTasks { task.cancel() }
        // Forget them.
        arrowTasks.removeAll()
    }

    /// Unregisters Esc, ⌘K and the arrows; ⌘1…⌘9 and clicks elsewhere stay.
    public func releaseKeys() {
        // Ending a task unregisters its hotkey.
        for task in keyTasks { task.cancel() }
        // Forget them.
        keyTasks.removeAll()
        // The arrows, too.
        releaseArrows()
    }

    /// Registers one hotkey for as long as its listening task runs.
    /// - Parameters:
    ///   - shortcut: The key combination.
    ///   - action: What a key-down does.
    /// - Returns: The task that keeps it registered.
    @discardableResult
    private func listen(
        to shortcut: KeyboardShortcuts.Shortcut, _ action: @escaping @MainActor () -> Void
    ) -> Task<Void, Never> {
        // The hotkey is registered while this loop runs.
        let task = Task { @MainActor in
            // Each key-down runs the action.
            for await event in KeyboardShortcuts.events(for: shortcut) where event == .keyDown {
                // Run it.
                action()
            }
        }
        // Keep the task so stop() can end it.
        hotkeyTasks.append(task)
        // For the arrows.
        return task
    }
}
