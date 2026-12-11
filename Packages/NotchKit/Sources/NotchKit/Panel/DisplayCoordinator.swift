// AppKit provides NSScreen and the screen-parameters notification.
import AppKit
// NotchUI provides the motion system and metrics.
import NotchUI

/// Keeps one island per connected display (CORE-01, CORE-02).
///
/// It recomputes every notch when macOS reports a display change (plugging in a monitor, changing
/// resolution, opening the lid), adds islands for new displays and removes islands for displays
/// that went away. It listens to one notification and holds no timers.
@MainActor
public final class DisplayCoordinator {
    /// Typed preferences, passed to each island.
    private let settings: SettingsStore
    /// The shared motion system.
    private let motion: MotionSystem
    /// The shared tab registry.
    private let tabs: TabRegistry
    /// App-level actions for island buttons.
    private let actions: IslandActions
    /// Size constants.
    private let metrics: IslandMetrics
    /// One panel controller per display.
    private var panels: [DisplayID: NotchPanelController] = [:]
    /// The screen-change observer, present between start and stop.
    private var screenObserver: NSObjectProtocol?

    /// Creates the coordinator.
    /// - Parameters:
    ///   - settings: Typed preferences.
    ///   - motion: The shared motion system.
    ///   - tabs: The shared tab registry.
    ///   - actions: App-level actions for island buttons.
    ///   - metrics: Size constants.
    public init(
        settings: SettingsStore,
        motion: MotionSystem,
        tabs: TabRegistry,
        actions: IslandActions,
        metrics: IslandMetrics = .standard
    ) {
        // Store the settings.
        self.settings = settings
        // Store the motion system.
        self.motion = motion
        // Store the tabs.
        self.tabs = tabs
        // Store the actions.
        self.actions = actions
        // Store the metrics.
        self.metrics = metrics
    }

    /// Every live island, in display order.
    public var islands: [IslandController] {
        // Sort by display ID for a stable order.
        panels.keys.sorted().compactMap { panels[$0]?.island }
    }

    /// Creates islands for the current displays and starts following display changes.
    public func start() {
        // Already started.
        guard screenObserver == nil else { return }
        // Display changes arrive as one app notification.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Delivered on the main queue.
            MainActor.assumeIsolated {
                // Recompute everything.
                self?.rebuild()
            }
        }
        // Build the islands for the displays connected now.
        rebuild()
    }

    /// Removes every island and stops following display changes.
    public func stop() {
        // Remove the observer.
        if let screenObserver {
            // Stop listening.
            NotificationCenter.default.removeObserver(screenObserver)
        }
        // Forget it.
        screenObserver = nil
        // Tear down each panel.
        for panel in panels.values {
            // Close its window and stop its island.
            panel.tearDown()
        }
        // Forget them all.
        panels.removeAll()
    }

    /// The island on the display under the pointer, or on the main display.
    public func islandUnderPointer() -> IslandController? {
        // Where the pointer is, in screen coordinates.
        let pointer = NSEvent.mouseLocation
        // The screen containing it, or the main screen as a fallback.
        let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        // That screen's island.
        return screen?.displayID.flatMap { panels[$0]?.island }
    }

    /// Opens or closes the island under the pointer (the ⌃⌥N shortcut and the menu item).
    public func toggleIslandUnderPointer() {
        // Toggle it.
        islandUnderPointer()?.send(.toggle)
    }

    /// Re-reads every display and adds, updates or removes islands to match.
    private func rebuild() {
        // Displays seen this pass.
        var connected = Set<DisplayID>()
        // Walk every screen macOS reports.
        for screen in NSScreen.screens {
            // Screens without an ID can't be tracked.
            guard let displayID = screen.displayID else { continue }
            // Mark it connected.
            connected.insert(displayID)
            // Where its notch is now.
            let geometry = NotchGeometry.resolve(for: screen, metrics: metrics)
            // The layout for that geometry.
            let layout = IslandLayout(geometry: geometry, metrics: metrics)
            // Update an existing island, or create a new one.
            if let existing = panels[displayID] {
                // Give the island its new layout.
                existing.island.updateLayout(layout)
                // Move the window to match.
                existing.layoutDidChange()
            } else {
                // A new island for a new display.
                let island = IslandController(
                    displayID: displayID, layout: layout, settings: settings, motion: motion,
                    scheduler: TaskIslandScheduler(), input: SystemIslandInputMonitor())
                // Its window.
                let panel = NotchPanelController(island: island, tabs: tabs, motion: motion, actions: actions)
                // Track it.
                panels[displayID] = panel
                // Put it on screen.
                island.send(.show)
                // Log the geometry (no user data).
                Log.displays.info(
                    "island on display \(displayID): notch \(String(describing: geometry.notchRect), privacy: .public), hardware \(geometry.hasHardwareNotch)"
                )
            }
        }
        // Remove islands whose display went away.
        for displayID in panels.keys where !connected.contains(displayID) {
            // Close its window and stop its island.
            panels[displayID]?.tearDown()
            // Forget it.
            panels[displayID] = nil
            // Log it.
            Log.displays.info("display \(displayID) disconnected")
        }
    }
}
