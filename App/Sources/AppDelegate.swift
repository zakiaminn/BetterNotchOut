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
    /// Header buttons that the core and features add.
    private let buttons = HeaderButtonRegistry()
    /// Status items beside the notch.
    private let status = StatusRegistry()
    /// Live activities on the closed island.
    private let activities = ActivityCenter()
    /// Cards features offer to the Home tab.
    private let homeCards = HomeCardRegistry()
    /// Commands for the palette, knocks and the wheel.
    private let commands = CommandRegistry()
    /// Whether the screen is locked, shared by the islands and the features.
    private let screenLock = ScreenLock()
    /// What features let the lock screen, the desktop widgets and the pet show.
    private let glances = GlanceCenter()
    /// Connected displays, for Settings.
    private let directory = DisplayDirectory()
    /// Permission states and explanations.
    private let permissions = PermissionsCenter()
    /// Open at login.
    private let loginItem = LoginItemController()
    /// Every Settings page.
    private let catalog = SettingsCatalog()
    /// Starts and stops features to match their switches.
    private let features: FeatureRegistry
    /// Clears, resets and uninstalls.
    private let housekeeper: Housekeeper
    /// Shares settings with the user's other Macs.
    private let settingsSync: SettingsSync
    /// Looks for updates, if the user wants that.
    private let updates: UpdateController
    /// Keeps macOS's reports about crashes of the app, on this Mac.
    private let crashLogs: CrashLogs
    /// The tour for new users and what's new after an update.
    private let welcome: WelcomeController
    /// The Settings window, created on demand.
    private let settingsWindow: SettingsWindowController
    /// The services every island shares.
    private let services: IslandServices
    /// One island per display.
    private let displays: DisplayCoordinator
    /// Tabs moved to the menu bar.
    private let menuBarTabs: MenuBarTabsController
    /// ⌃⌥N, ⌥Space, per-tab shortcuts and the emergency shortcut.
    private let shortcuts: ShortcutCenter
    /// The menu bar item.
    private let menuBar: MenuBarController
    #if DEBUG
        /// Terminal commands for on-device checks (debug builds only).
        private let debugCommands: DebugCommands
    #endif

    /// Builds the object graph; nothing starts until the app finishes launching.
    override init() {
        // Whether the app was here before; ask before the shortcuts store their first keys.
        let hadSettings = WelcomeKind.hasSettings(domain: AppPlaces.current.defaultsDomain)
        // Local copies so the closures below don't capture self before init finishes.
        let settings = settings
        // The tab registry.
        let tabs = tabs
        // The header-button registry.
        let buttons = buttons
        // The status registry.
        let status = status
        // The activity center.
        let activities = activities
        // The Home card registry.
        let homeCards = homeCards
        // The permissions center.
        let permissions = permissions
        // Local copy of the commands.
        let commands = commands
        // The lock state.
        let screenLock = screenLock
        // The login item.
        let loginItem = loginItem
        // The Settings pages.
        let catalog = catalog
        // Discover features in our own binary.
        let features = FeatureRegistry(
            featureTypes: BuiltInFeatures.all(), settings: settings, permissions: permissions, tabs: tabs,
            buttons: buttons, status: status, activities: activities, homeCards: homeCards, commands: commands,
            screenLock: screenLock, glances: glances)
        // Keep it.
        self.features = features
        // Where this copy of the app keeps its things.
        let places = AppPlaces.current
        // With macOS's own tools.
        housekeeper = Housekeeper(
            places: places, settings: settings, features: features, tools: .real(loginItem: loginItem))
        // Features start and stop when a switch changes on another Mac.
        settingsSync = SettingsSync(settings: settings, places: places) { await features.reconcile() }
        // A program of its own does the work.
        updates = UpdateController(settings: settings, language: { Languages.current == "en" ? "" : Languages.current })
        // In the app's own folder.
        crashLogs = CrashLogs(settings: settings)
        // Refresh live states whenever Settings opens.
        let settingsWindow = SettingsWindowController(catalog: catalog, settings: settings) {
            // Login items can change in System Settings behind our back.
            loginItem.refresh()
            // So can permissions.
            Task { await permissions.refresh() }
        }
        // Keep it.
        self.settingsWindow = settingsWindow
        // Features point at settings too.
        activities.settingsHandler = { settingsWindow.show(pageID: $0) }
        // Shown once per version, or on request from the guide.
        welcome = WelcomeController(
            settings: settings, features: features, permissions: permissions, loginItem: loginItem, updates: updates,
            activities: activities, hadSettings: hadSettings, openSettings: { settingsWindow.show(pageID: $0) })
        // The coordinator is made after the actions that call it, so they reach it through this.
        let relay = CoordinatorRelay()
        // The island's buttons and menus open Settings and hide the islands.
        let actions = IslandActions(
            openSettings: { settingsWindow.show(pageID: $0) },
            toggleHidden: { relay.coordinator?.toggleHidden() })
        // Everything an island reads.
        let services = IslandServices(
            settings: settings, motion: motion, tabs: tabs, buttons: buttons, status: status, activities: activities,
            homeCards: homeCards, commands: commands, screenLock: screenLock, actions: actions)
        // Keep them.
        self.services = services
        // Islands for every display.
        let displays = DisplayCoordinator(services: services, directory: directory)
        // Let the actions reach it.
        relay.coordinator = displays
        // Keep it.
        self.displays = displays
        // Tabs moved to the menu bar.
        menuBarTabs = MenuBarTabsController(services: services)
        // Shortcuts toggle or hide the islands, open tabs, or force-quit in an emergency.
        shortcuts = ShortcutCenter(
            settings: settings,
            onToggleIsland: { displays.toggleIslandUnderPointer() },
            onEmergency: { AppLifecycle.forceQuit() },
            tabs: tabs,
            onToggleHidden: { displays.toggleHidden() },
            onOpenTab: { displays.openTab($0) })
        // The menu bar item reaches the same actions.
        menuBar = MenuBarController(
            loginItem: loginItem,
            onToggleIsland: { displays.toggleIslandUnderPointer() },
            onToggleHidden: { displays.toggleHidden() },
            isHidden: { displays.isUserHidden },
            onOpenSettings: { settingsWindow.show() })
        #if DEBUG
            // Terminal commands for on-device checks.
            debugCommands = DebugCommands(displays: displays, services: services, welcome: welcome)
        #endif
        // NSObject's initializer.
        super.init()
    }

    /// Starts everything, in the order that gets the island on screen soonest.
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Measure launch-to-pill (budget: ≤ 400 ms warm).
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
        // ⌘A, ⌘C, ⌘V and friends in text fields.
        EditMenu.install()
        // Follow Reduce Motion.
        motion.start()
        // Islands on every display.
        displays.start()
        // The pill is visible from here.
        Log.signposter.endInterval("launch", launch)
        // A language that was chosen once may not be in the app any more. Before any feature asks for the user's.
        Languages.removeLeftovers()
        // Global shortcuts.
        shortcuts.start()
        // Tabs the user moved to the menu bar.
        menuBarTabs.start()
        #if DEBUG
            // Listen for Terminal commands.
            debugCommands.start()
        #endif
        // The menu bar item.
        menuBar.install()
        // Accessibility and friends.
        permissions.registerCoreDescriptors()
        // And what else the enabled features can't run without, before the first check.
        features.registerPermissions()
        // Follow permission changes.
        permissions.start()
        // Settings pages.
        CoreSettingsPages.register(
            in: catalog,
            services: CoreSettingsServices(
                settings: settings, features: features, permissions: permissions, loginItem: loginItem,
                island: services, displays: directory,
                housekeeping: HousekeepingServices(housekeeper: housekeeper, sync: settingsSync), updates: updates,
                welcome: welcome, crashLogs: crashLogs))
        // The app's own commands for the palette: tabs, settings and a few actions.
        CoreCommands.register(in: commands, services: services, catalog: catalog) { [displays] tabID in
            // Opens the island; never closes it.
            displays.islandUnderPointer()?.showTab(tabID)
        }
        // Read permissions, then start the enabled features.
        Task {
            // Current permission states first, so features don't start then stop.
            await permissions.refresh()
            // Start features whose switches are on.
            await features.start()
            // Settings from other Macs, if the user shares them.
            settingsSync.start()
            // The daily look for updates, if it's on.
            updates.start()
            // macOS hands over a report at the start after a crash.
            crashLogs.start()
            // The tour on the first start, or what's new after an update.
            welcome.start()
        }
        // Note the launch.
        Log.app.info("launched with \(self.features.featureTypes.count) features")
    }

    /// Stops features cleanly before quitting.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Stop asynchronously, then tell AppKit to finish quitting.
        Task {
            // Nothing changes from outside any more.
            settingsSync.stop()
            // No check any more.
            updates.stop()
            // Every feature releases its resources.
            await features.stopAll()
            // Close the islands.
            displays.stop()
            // Remove menu-bar tabs.
            menuBarTabs.stop()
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

    /// Someone opened a `betternotchout://` link. The center shows a message if the user allows it;
    /// links can't do anything else.
    func application(_ application: NSApplication, open urls: [URL]) {
        // Each one.
        for url in urls { IslandMessageCenter.shared.open(url) }
    }

    /// Opening the app again (Finder, Spotlight, `open`) shows Settings, since there's no main window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Show Settings.
        settingsWindow.show()
        // We handled it.
        return false
    }
}

/// Lets closures made before the display coordinator reach it once it exists.
@MainActor
final class CoordinatorRelay {
    /// The coordinator, set right after it's made.
    weak var coordinator: DisplayCoordinator?
}
