// AppKit provides the application delegate protocol.
import AppKit
// The feature list.
import Features
// The core services.
import NotchKit
// The motion system.
import NotchUI

/// Builds every service at launch, wires them together, and tears them down at quit.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Typed preferences.
    private let settings = SettingsStore()
    /// The shared spring system.
    private let motion = MotionSystem()
    /// Tabs that features add to the open island.
    private let tabs = TabRegistry()
    /// Permission states and explanations.
    private let permissions = PermissionsCenter()
    /// Open at login.
    private let loginItem = LoginItemController()
    /// Every Settings page.
    private let catalog = SettingsCatalog()
    /// Starts and stops features to match their switches.
    private let features: FeatureRegistry
    /// The Settings window, created on demand.
    private let settingsWindow: SettingsWindowController
    /// One island per display.
    private let displays: DisplayCoordinator
    /// ⌃⌥N and the emergency shortcut.
    private let shortcuts: ShortcutCenter
    /// The menu bar item.
    private let menuBar: MenuBarController

    /// Builds the object graph; nothing starts until the app finishes launching.
    override init() {
        // Local copies so the closures below don't capture self before init finishes.
        let settings = settings
        // The tab registry.
        let tabs = tabs
        // The permissions center.
        let permissions = permissions
        // The login item.
        let loginItem = loginItem
        // The Settings pages.
        let catalog = catalog
        // Discover features in our own binary.
        let features = FeatureRegistry(
            featureTypes: BuiltInFeatures.all(), settings: settings, permissions: permissions, tabs: tabs)
        // Keep it.
        self.features = features
        // Refresh live states whenever Settings opens.
        let settingsWindow = SettingsWindowController(catalog: catalog) {
            // Login items can change in System Settings behind our back.
            loginItem.refresh()
            // So can permissions.
            Task { await permissions.refresh() }
        }
        // Keep it.
        self.settingsWindow = settingsWindow
        // The island's gear button opens Settings.
        let actions = IslandActions(openSettings: { settingsWindow.show() })
        // Islands for every display.
        let displays = DisplayCoordinator(settings: settings, motion: motion, tabs: tabs, actions: actions)
        // Keep it.
        self.displays = displays
        // Shortcuts toggle the island under the pointer, or force-quit in an emergency.
        shortcuts = ShortcutCenter(
            settings: settings,
            onToggleIsland: { displays.toggleIslandUnderPointer() },
            onEmergency: { AppLifecycle.forceQuit() })
        // The menu bar item reaches the same actions.
        menuBar = MenuBarController(
            loginItem: loginItem,
            onToggleIsland: { displays.toggleIslandUnderPointer() },
            onOpenSettings: { settingsWindow.show() })
        // NSObject's initializer.
        super.init()
    }

    /// Starts everything, in the order that gets the island on screen soonest.
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Measure launch-to-pill (PRD §6 budget: ≤ 400 ms warm).
        let launch = Log.signposter.beginInterval("launch")
        // A second copy would draw a second island on every notch.
        if AppLifecycle.isAnotherInstanceRunning() {
            // Explain in the log.
            Log.app.notice("another copy is already running; quitting")
            // Leave without starting anything.
            AppLifecycle.forceQuit()
        }
        // Bring old preferences up to date.
        settings.migrate(CoreSettings.migrations)
        // Follow Reduce Motion.
        motion.start()
        // Islands on every display.
        displays.start()
        // The pill is visible from here.
        Log.signposter.endInterval("launch", launch)
        // Global shortcuts.
        shortcuts.start()
        // The menu bar item.
        menuBar.install()
        // Accessibility and friends.
        permissions.registerCoreDescriptors()
        // Follow permission changes.
        permissions.start()
        // Settings pages.
        CoreSettingsPages.register(
            in: catalog,
            services: CoreSettingsServices(
                settings: settings, features: features, permissions: permissions, loginItem: loginItem))
        // Read permissions, then start the enabled features.
        Task {
            // Current permission states first, so features don't start then stop.
            await permissions.refresh()
            // Start features whose switches are on.
            await features.start()
        }
        // Note the launch.
        Log.app.info("launched with \(self.features.featureTypes.count) features")
    }

    /// Stops features cleanly before quitting.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Stop asynchronously, then tell AppKit to finish quitting.
        Task {
            // Every feature releases its resources.
            await features.stopAll()
            // Close the islands.
            displays.stop()
            // Unregister hotkeys.
            shortcuts.stop()
            // Stop observing permissions.
            permissions.stop()
            // Stop observing Reduce Motion.
            motion.stop()
            // Let AppKit quit.
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        // Wait for the reply above.
        return .terminateLater
    }

    /// Opening the app again (Finder, Spotlight, `open`) shows Settings, since there's no main window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Show Settings.
        settingsWindow.show()
        // We handled it.
        return false
    }
}
