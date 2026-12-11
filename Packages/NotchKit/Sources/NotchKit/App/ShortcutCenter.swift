// AppKit provides NSMenuItem.
import AppKit
// KeyboardShortcuts registers system-wide hotkeys without any permission.
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    /// ⌃⌥N: open or close the island under the pointer (CORE-04, INP-01). Recordable in Settings.
    public static let toggleIsland = Self("toggleIsland", initial: .init(.n, modifiers: [.control, .option]))
}

/// Registers the app-wide shortcuts: the island toggle and the emergency quit (CORE-12).
///
/// Both use Carbon hotkeys through KeyboardShortcuts: no Accessibility or Input Monitoring
/// permission, and no CPU cost until the keys are pressed.
@MainActor
public final class ShortcutCenter {
    /// ⌃⌥⌘⎋: force-quits the app when it misbehaves. Fixed (not recordable) so it's always the same.
    public static let emergencyShortcut = KeyboardShortcuts.Shortcut(.escape, modifiers: [.control, .option, .command])

    /// Typed preferences (the emergency switch).
    private let settings: SettingsStore
    /// What the toggle shortcut does.
    private let onToggleIsland: @MainActor () -> Void
    /// What the emergency shortcut does.
    private let onEmergency: @MainActor () -> Void
    /// The loop listening to the emergency hotkey; cancelling it unregisters the hotkey.
    private var emergencyTask: Task<Void, Never>?
    /// Follows the emergency switch in Settings.
    private var emergencySubscription: ChangeSubscription?
    /// Whether start() has run.
    private var isStarted = false

    /// Creates the center.
    /// - Parameters:
    ///   - settings: Typed preferences.
    ///   - onToggleIsland: Runs when ⌃⌥N (or the user's own shortcut) is pressed.
    ///   - onEmergency: Runs when ⌃⌥⌘⎋ is pressed and the switch is on.
    public init(
        settings: SettingsStore,
        onToggleIsland: @escaping @MainActor () -> Void,
        onEmergency: @escaping @MainActor () -> Void
    ) {
        // Store the settings.
        self.settings = settings
        // Store the toggle action.
        self.onToggleIsland = onToggleIsland
        // Store the emergency action.
        self.onEmergency = onEmergency
    }

    /// Registers the shortcuts.
    public func start() {
        // Only once.
        guard !isStarted else { return }
        // Remember it ran.
        isStarted = true
        // The toggle fires on key-down.
        KeyboardShortcuts.onKeyDown(for: .toggleIsland) { [weak self] in
            // Open or close the island.
            self?.onToggleIsland()
        }
        // Apply the emergency switch as it is now.
        applyEmergency(enabled: settings[CoreSettings.emergencyShortcutEnabled])
        // And follow it when the user flips it.
        emergencySubscription = settings.onChange(of: CoreSettings.emergencyShortcutEnabled) { [weak self] enabled in
            // Register or unregister.
            self?.applyEmergency(enabled: enabled)
        }
    }

    /// Unregisters the shortcuts.
    public func stop() {
        // Remove the toggle handler (this also unregisters its hotkey).
        KeyboardShortcuts.removeHandler(for: .toggleIsland)
        // Unregister the emergency hotkey.
        applyEmergency(enabled: false)
        // Stop following the switch.
        emergencySubscription?.cancel()
        // Forget it.
        emergencySubscription = nil
        // Allow start() again.
        isStarted = false
    }

    /// Shows the toggle shortcut next to a menu item.
    /// - Parameter menuItem: The "Open Island" item in the menu bar menu.
    public static func showToggleShortcut(on menuItem: NSMenuItem) {
        // KeyboardShortcuts keeps the menu item in sync with the user's choice.
        menuItem.setShortcut(for: .toggleIsland)
    }

    /// Registers or unregisters the emergency hotkey.
    /// - Parameter enabled: The switch position.
    private func applyEmergency(enabled: Bool) {
        // Turning off (or re-applying) always starts from no listener.
        emergencyTask?.cancel()
        // Forget it.
        emergencyTask = nil
        // Off: nothing more to do.
        guard enabled else { return }
        // Listen to the fixed shortcut; the hotkey stays registered while the loop runs.
        emergencyTask = Task { @MainActor [weak self] in
            // Each key-down triggers the emergency action.
            for await event in KeyboardShortcuts.events(for: Self.emergencyShortcut) where event == .keyDown {
                // Log first: this ends the process.
                Log.app.notice("emergency shortcut pressed")
                // Run it.
                self?.onEmergency()
            }
        }
    }
}
