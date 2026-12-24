// AppKit provides NSMenuItem.
import AppKit
// KeyboardShortcuts registers system-wide hotkeys without any permission.
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    /// ⌃⌥N: open or close the island under the pointer (CORE-04, INP-01). Recordable in Settings.
    public static let toggleIsland = KnownShortcuts.remember(
        Self("toggleIsland", initial: .init(.n, modifiers: [.control, .option])))
    /// ⌥Space: hide every island at once, or show them again (BEH-06). Recordable in Settings.
    public static let hideIsland = KnownShortcuts.remember(
        Self("hideIsland", initial: .init(.space, modifiers: [.option])))

    /// The recordable shortcut that opens the island on one tab (CORE-07); none by default.
    /// - Parameter tabID: The tab's ID.
    public static func tab(_ tabID: String) -> Self {
        // One name per tab, stored under its own defaults key.
        Self("tab.\(tabID)")
    }
}

/// Registers the app-wide shortcuts: the island toggle, the hide shortcut, one per tab, and the
/// emergency quit (CORE-04, CORE-07, BEH-06, CORE-12).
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
    /// What the hide shortcut does.
    private let onToggleHidden: @MainActor () -> Void
    /// What a tab's shortcut does.
    private let onOpenTab: @MainActor (String) -> Void
    /// The tabs, for per-tab shortcuts.
    private let tabs: TabRegistry?
    /// Tabs whose shortcut handler is registered.
    private var registeredTabIDs: Set<String> = []
    /// Follows tabs coming and going.
    private var tabsSubscription: ChangeSubscription?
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
    ///   - tabs: The tabs, for per-tab shortcuts; nil for none.
    ///   - onToggleHidden: Runs when ⌥Space (or the user's own shortcut) is pressed.
    ///   - onOpenTab: Runs when a tab's shortcut is pressed.
    public init(
        settings: SettingsStore,
        onToggleIsland: @escaping @MainActor () -> Void,
        onEmergency: @escaping @MainActor () -> Void,
        tabs: TabRegistry? = nil,
        onToggleHidden: @escaping @MainActor () -> Void = {},
        onOpenTab: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        // Store the settings.
        self.settings = settings
        // Store the toggle action.
        self.onToggleIsland = onToggleIsland
        // Store the emergency action.
        self.onEmergency = onEmergency
        // Store the tabs.
        self.tabs = tabs
        // Store the hide action.
        self.onToggleHidden = onToggleHidden
        // Store the tab action.
        self.onOpenTab = onOpenTab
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
        // The hide shortcut fires on key-down too.
        KeyboardShortcuts.onKeyDown(for: .hideIsland) { [weak self] in
            // Hide or show every island.
            self?.onToggleHidden()
        }
        // One handler per tab.
        syncTabShortcuts()
        // And again whenever tabs come or go.
        tabsSubscription = tabs?.onChange { [weak self] in
            // Add and remove handlers.
            self?.syncTabShortcuts()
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
        // Remove the hide handler.
        KeyboardShortcuts.removeHandler(for: .hideIsland)
        // Remove every tab handler.
        for tabID in registeredTabIDs {
            // Unregister it.
            KeyboardShortcuts.removeHandler(for: .tab(tabID))
        }
        // Forget them.
        registeredTabIDs.removeAll()
        // Stop following tabs.
        tabsSubscription?.cancel()
        // Forget the subscription.
        tabsSubscription = nil
        // Unregister the emergency hotkey.
        applyEmergency(enabled: false)
        // Stop following the switch.
        emergencySubscription?.cancel()
        // Forget it.
        emergencySubscription = nil
        // Allow start() again.
        isStarted = false
    }

    /// Registers a handler for each tab that has none, and removes handlers of tabs that went away.
    /// A handler costs nothing until the user records a shortcut for its tab.
    private func syncTabShortcuts() {
        // The tabs that exist now.
        let current = Set(tabs?.tabs.map(\.id) ?? [])
        // Tabs that went away.
        for tabID in registeredTabIDs.subtracting(current) {
            // Unregister it.
            KeyboardShortcuts.removeHandler(for: .tab(tabID))
        }
        // New tabs.
        for tabID in current.subtracting(registeredTabIDs) {
            // Open the island on it when pressed.
            KeyboardShortcuts.onKeyDown(for: .tab(tabID)) { [weak self] in
                // Open or close on this tab.
                self?.onOpenTab(tabID)
            }
        }
        // Remember the set.
        registeredTabIDs = current
    }

    /// Shows the hide shortcut next to a menu item.
    /// - Parameter menuItem: The "Hide Island" item in the menu bar menu.
    public static func showHideShortcut(on menuItem: NSMenuItem) {
        // KeyboardShortcuts keeps the menu item in sync with the user's choice.
        menuItem.setShortcut(for: .hideIsland)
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
