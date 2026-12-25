// CoreGraphics provides CGFloat.
import CoreGraphics
// NotchUI provides the motion system and theme.
import NotchUI

/// Actions the island's views and menus can trigger in the rest of the app.
public struct IslandActions {
    /// Opens the Settings window, optionally on a page (`CorePageID`).
    public var openSettings: @MainActor (_ pageID: String?) -> Void
    /// Hides every island until shown again, or shows them (BEH-06).
    public var toggleHidden: @MainActor () -> Void

    /// Creates the action set.
    /// - Parameters:
    ///   - openSettings: Opens the Settings window on a page.
    ///   - toggleHidden: Hides or shows every island.
    public init(
        openSettings: @escaping @MainActor (_ pageID: String?) -> Void,
        toggleHidden: @escaping @MainActor () -> Void = {}
    ) {
        // Store the Settings action.
        self.openSettings = openSettings
        // Store the hide action.
        self.toggleHidden = toggleHidden
    }
}

/// The shared services every island, panel and island view reads, bundled so they travel together.
@MainActor
public final class IslandServices {
    /// Typed preferences.
    public let settings: SettingsStore
    /// The shared motion system.
    public let motion: MotionSystem
    /// Tabs features added.
    public let tabs: TabRegistry
    /// Header buttons features added.
    public let buttons: HeaderButtonRegistry
    /// Status items beside the notch.
    public let status: StatusRegistry
    /// Live activities on the closed island (CORE-09).
    public let activities: ActivityCenter
    /// Cards running features offer to the Home tab (HOME-02).
    public let homeCards: HomeCardRegistry
    /// Commands the palette, knocks and the wheel can run.
    public let commands: CommandRegistry
    /// Whether the screen is locked, and the way onto the lock screen (LOCK-01).
    public let screenLock: ScreenLock
    /// App-level actions.
    public let actions: IslandActions

    /// Bundles the services.
    /// - Parameters:
    ///   - settings: Typed preferences.
    ///   - motion: The shared motion system.
    ///   - tabs: The tab registry.
    ///   - buttons: The header-button registry.
    ///   - status: The status registry.
    ///   - activities: The activity center.
    ///   - homeCards: The Home card registry.
    ///   - commands: The command registry.
    ///   - screenLock: Whether the screen is locked.
    ///   - actions: App-level actions.
    public init(
        settings: SettingsStore,
        motion: MotionSystem,
        tabs: TabRegistry,
        buttons: HeaderButtonRegistry,
        status: StatusRegistry,
        activities: ActivityCenter = ActivityCenter(),
        homeCards: HomeCardRegistry = HomeCardRegistry(),
        commands: CommandRegistry = CommandRegistry(),
        screenLock: ScreenLock = .inert(),
        actions: IslandActions
    ) {
        // Store the settings.
        self.settings = settings
        // Store the motion system.
        self.motion = motion
        // Store the tabs.
        self.tabs = tabs
        // Store the buttons.
        self.buttons = buttons
        // Store the status items.
        self.status = status
        // Store the activities.
        self.activities = activities
        // Store the Home cards.
        self.homeCards = homeCards
        // Store the commands.
        self.commands = commands
        // Store the lock state.
        self.screenLock = screenLock
        // Store the actions.
        self.actions = actions
        // The core's own header buttons.
        Self.addBuiltInButtons(to: buttons)
    }

    /// Adds Pin, Settings and Hide to the header-button registry (CORE-08, BEH-06, BEH-08).
    /// - Parameter registry: The registry.
    static func addBuiltInButtons(to registry: HeaderButtonRegistry) {
        // Pin keeps the panel open.
        registry.add(
            IslandHeaderButton(
                id: HeaderButtonID.pin, title: String(localized: "Pin", bundle: .texts), systemImage: "pin",
                activeSystemImage: "pin.fill", isActive: { $0.island?.isPinned == true },
                action: { context in context.island.map { $0.setPinned(!$0.isPinned) } }))
        // Settings opens the Settings window.
        registry.add(
            IslandHeaderButton(
                id: HeaderButtonID.settings, title: String(localized: "Settings", bundle: .texts),
                systemImage: "gearshape", activeSystemImage: nil, isActive: { _ in false },
                action: { $0.actions.openSettings(nil) }))
        // Hide takes every island off screen until it's shown again.
        registry.add(
            IslandHeaderButton(
                id: HeaderButtonID.hide, title: String(localized: "Hide Island", bundle: .texts),
                systemImage: "eye.slash", activeSystemImage: nil, isActive: { _ in false },
                action: { $0.actions.toggleHidden() }))
    }

    /// The theme built from the Appearance settings (LOOK-03…08, LOOK-10).
    public var theme: IslandTheme {
        // Shorthand.
        let settings = settings
        // Read every piece; unparseable colors fall back to the defaults.
        let fill = IslandFill(
            style: settings[AppearanceSettings.fillStyle],
            primary: RGBAColor(hex: settings[AppearanceSettings.fillColor]) ?? IslandFill.black.primary,
            secondary: RGBAColor(hex: settings[AppearanceSettings.fillSecondColor]) ?? IslandFill.black.secondary,
            angle: settings[AppearanceSettings.fillAngle],
            opacity: settings[AppearanceSettings.fillOpacity],
            fadesBottomEdge: settings[AppearanceSettings.fadeBottomEdge])
        // Combine with the rest.
        return IslandTheme(
            fill: fill,
            material: settings[AppearanceSettings.material],
            translucency: settings[AppearanceSettings.translucency],
            highlightsEdge: settings[AppearanceSettings.highlightEdge],
            pillMatchesPanel: settings[AppearanceSettings.pillMatchesPanel],
            monochrome: settings[AppearanceSettings.monochrome],
            colorCodedLevels: settings[AppearanceSettings.colorCodedLevels],
            fontDesign: settings[AppearanceSettings.fontDesign],
            textSize: settings[AppearanceSettings.textSize],
            layoutScale: minimalScale)
    }

    /// Whether resting the pointer on the island shows the top activity's hover view instead of
    /// opening the panel (CORE-09, MUS-02).
    public var activityHoldsPeek: Bool {
        // The setting, and a top activity with a hover view.
        settings[ActivitySettings.hoverShowsDetails] && activities.arrangement.primary?.expanded != nil
    }

    /// Whether anything is going on beside the notch: a status item or a live activity. The
    /// invisible-until-hover island stays visible while there is (BEH-01).
    public var hasClosedContent: Bool {
        // Either kind counts.
        status.hasItems || activities.arrangement.primary != nil
    }

    /// The minimal layout's scale, or 1 when it's off (LOOK-10).
    public var minimalScale: CGFloat {
        // From the shared settings.
        Self.minimalScale(in: settings)
    }

    /// The minimal layout's scale in some settings, or 1 when it's off (LOOK-10).
    /// - Parameter settings: The settings.
    public static func minimalScale(in settings: SettingsStore) -> CGFloat {
        // Only while the minimal layout is on.
        guard settings[AppearanceSettings.minimalEnabled] else { return 1 }
        // Clamp to the allowed range.
        return min(
            max(settings[AppearanceSettings.minimalScale], AppearanceSettings.minimalScaleRange.lowerBound),
            AppearanceSettings.minimalScaleRange.upperBound)
    }

    /// The tab arrangement for a bar that fits `capacity` tabs (CORE-07, LOOK-10).
    /// - Parameter capacity: The most tabs the bar fits.
    public func arrangement(barCapacity capacity: Int = .max) -> TabArrangement {
        // The minimal layout limits the bar to its own list.
        let onlyIDs = settings[AppearanceSettings.minimalEnabled] ? settings[AppearanceSettings.minimalTabs] : nil
        // Arrange the registered tabs by the user's choices.
        return TabArrangement(
            tabs: tabs.tabs,
            order: settings[TabSettings.order],
            unfavorited: settings[TabSettings.unfavorited],
            menuBar: settings[TabSettings.menuBar],
            onlyIDs: onlyIDs,
            barCapacity: capacity)
    }

    /// The tab arrangement for an island's open layout, with as many bar tabs as fit (CORE-07).
    /// - Parameter layout: The island's layout.
    public func arrangement(for layout: IslandLayout) -> TabArrangement {
        // How the bar divides the width.
        let bar = tabBarGeometry(for: layout)
        // Arrange with that capacity.
        return arrangement(barCapacity: bar.capacity)
    }

    /// How an island's notch row and tab bar divide their width.
    /// - Parameter layout: The island's layout.
    public func tabBarGeometry(for layout: IslandLayout) -> TabBarGeometry {
        // Placement, labels and scale from the settings.
        TabBarGeometry(
            layout: layout, placement: settings[TabSettings.placement], showLabels: settings[TabSettings.showLabels],
            scale: minimalScale)
    }

    /// Whether a tab is a favorite (in the bar rather than All Tools).
    /// - Parameter id: The tab's ID.
    public func isFavorite(_ id: String) -> Bool {
        // Favorites are the tabs not moved out.
        !settings[TabSettings.unfavorited].contains(id)
    }

    /// Moves a tab into the bar or into All Tools (CORE-07).
    /// - Parameters:
    ///   - id: The tab's ID.
    ///   - favorite: True for the bar.
    public func setFavorite(_ id: String, _ favorite: Bool) {
        // The current list of tabs moved out.
        var list = settings[TabSettings.unfavorited]
        // Drop it first so it's never listed twice.
        list.removeAll { $0 == id }
        // Add it back when it's leaving the bar.
        if !favorite { list.append(id) }
        // Save.
        settings[TabSettings.unfavorited] = list
    }

    /// Moves a tab to the menu bar or back into the island (CORE-07).
    /// - Parameters:
    ///   - id: The tab's ID.
    ///   - inMenuBar: True for the menu bar.
    public func setInMenuBar(_ id: String, _ inMenuBar: Bool) {
        // The current list.
        var list = settings[TabSettings.menuBar]
        // Drop it first so it's never listed twice.
        list.removeAll { $0 == id }
        // Add it back when it's moving out.
        if inMenuBar { list.append(id) }
        // Save.
        settings[TabSettings.menuBar] = list
    }

    /// The header buttons to show, in order (CORE-08, LOOK-10).
    public var visibleHeaderButtons: [IslandHeaderButton] {
        // The minimal layout uses its own list.
        let chosen =
            settings[AppearanceSettings.minimalEnabled]
            ? settings[AppearanceSettings.minimalButtons] : settings[TabSettings.headerButtons]
        // Keep only buttons that exist.
        return buttons.visible(chosen)
    }
}
