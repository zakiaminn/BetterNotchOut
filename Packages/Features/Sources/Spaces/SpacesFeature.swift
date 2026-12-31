// AppKit announces switching desktops.
import AppKit
// ColorSync names displays the way the window server does.
import ColorSync
// NotchKit provides the Feature protocol and context.
import NotchKit
// SystemBridge lists the Spaces and presses the shortcuts.
import SystemBridge

/// What the Spaces feature needs from the outside world.
struct SpacesEnvironment {
    /// Lists the Spaces.
    var spaces: any SpaceListing
    /// Presses the system's shortcuts.
    var keys: any KeyTyping
    /// Reads the system's shortcuts.
    var shortcuts: @Sendable () -> DesktopShortcuts
    /// The UUID of the display with the pointer, as the window server names displays.
    var activeDisplay: @MainActor () -> String?
    /// The pause between two presses, so the system's animation keeps up.
    var pause: Duration

    /// The real world.
    @MainActor static var live: SpacesEnvironment {
        // Real Spaces and keys.
        SpacesEnvironment(
            spaces: SpacesBridge.shared, keys: SyntheticKeys.shared, shortcuts: { DesktopShortcuts.current() },
            activeDisplay: { SpacesFeature.displayUnderPointer() }, pause: .milliseconds(180))
    }
}

/// Names for desktops, switching between them from the notch, and a note saying which one is on
/// screen after a switch (WIN-05).
///
/// Reading the Spaces is private API behind a kill switch. Switching presses the shortcuts already
/// set in System Settings, so nothing private moves the user's windows around.
@MainActor
final class SpacesFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "spaces"
    /// Its place in Settings.
    static let group: FeatureGroup = .windows
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Desktops", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(localized: "Name your desktops, switch between them and see which one you're on.", bundle: .texts)
    }

    /// The tab's ID.
    static let tabID = "spaces"
    /// Goes one Space to the left.
    static let previousShortcut = FeatureShortcut(id, "previous")
    /// Goes one Space to the right.
    static let nextShortcut = FeatureShortcut(id, "next")

    /// The feature's context.
    private let context: FeatureContext
    /// The outside world.
    private let environment: SpacesEnvironment
    /// What the tab shows.
    let model = SpacesModel()
    /// The window server's last list, to see what changed.
    private var displays: [DisplaySpaces] = []
    /// Reads the Spaces, one time after another.
    private(set) var reading: Task<Void, Never>?
    /// Presses the shortcuts.
    private(set) var switching: Task<Void, Never>?

    /// Creates the feature with the real world.
    /// - Parameter context: The feature's context.
    convenience init(context: FeatureContext) {
        // Real Spaces.
        self.init(context: context, environment: .live)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's context.
    ///   - environment: The outside world.
    init(context: FeatureContext, environment: SpacesEnvironment) {
        // Kept.
        self.context = context
        // The world.
        self.environment = environment
    }

    /// Adds the tab, the shortcuts and the commands, and follows desktop switches.
    func start() async throws {
        // Clicking a desktop.
        model.go = { [weak self] entry in self?.go(to: entry, closesIsland: true) }
        // Renaming one.
        model.rename = { [weak self] entry, name in self?.rename(entry, to: name) }
        // The tab appearing: desktops may have been added or removed without a switch.
        model.refresh = { [weak self] in self?.read(announcing: false) }
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Desktops", bundle: .texts),
                systemImage: "squares.leading.rectangle", order: 66, preferredHeight: 120
            ) { [model] in SpacesTabView(model: model) })
        // Switches, however they're made.
        context.resources.observe(
            NSWorkspace.activeSpaceDidChangeNotification, in: NSWorkspace.shared.notificationCenter
        ) { [weak self] in self?.read(announcing: true) }
        // One to the left.
        context.onShortcut(Self.previousShortcut) { [weak self] in self?.step(by: -1) }
        // One to the right.
        context.onShortcut(Self.nextShortcut) { [weak self] in self?.step(by: 1) }
        // Names changed here or on the Settings page.
        context.onSettingChange(SpacesSettings.names) { [weak self] _ in self?.rebuild() }
        // For the palette and knocks.
        context.addCommands { [weak self] in self?.commands() ?? [] }
        // The current list.
        read(announcing: false)
        // Noted.
        context.logger.info("spaces started")
    }

    /// Removes everything.
    func stop() async {
        // A read on its way.
        await reading?.value
        // No more presses.
        switching?.cancel()
        // The tab, observers, shortcuts and commands.
        context.resources.releaseAll()
        // Noted.
        context.logger.info("spaces stopped")
    }

    // MARK: Reading

    /// Reads the Spaces off the main thread.
    /// - Parameter announcing: Whether to say which desktop is on screen now.
    func read(announcing: Bool) {
        // After a read still running, so an old answer never replaces a new one.
        let previous = reading
        // The read.
        reading = Task { [weak self, spaces = environment.spaces] in
            // In order.
            await previous?.value
            // The list.
            let found = await spaces.displays()
            // Shown.
            self?.apply(found, announcing: announcing)
        }
    }

    /// Takes a new list.
    /// - Parameters:
    ///   - found: The list, or nil when it can't be read.
    ///   - announcing: Whether to say which desktop is on screen now.
    private func apply(_ found: [DisplaySpaces]?, announcing: Bool) {
        // Whether it works on this macOS.
        model.isAvailable = found != nil
        // What was on screen before, by display.
        let before = Dictionary(displays.map { ($0.display, $0.current) }, uniquingKeysWith: { first, _ in first })
        // The new list.
        displays = found ?? []
        // Shown.
        rebuild()
        // Only after a switch, when wanted.
        guard announcing, context.settings.value(SpacesSettings.announces) else { return }
        // The display that changed.
        guard
            let changed = displays.firstIndex(where: { before[$0.display] != nil && before[$0.display] != $0.current }),
            let entry = model.entries.first(where: { $0.display == changed && $0.isCurrent })
        else { return }
        // Its desktop's name.
        context.showPopup(
            IslandPopup(
                systemImage: entry.number == nil ? "arrow.up.left.and.arrow.down.right" : "squares.leading.rectangle",
                title: entry.title, duration: 1.2, group: "spaces"))
    }

    /// Rebuilds the entries with the current names.
    private func rebuild() {
        // From the last list.
        model.entries = DesktopList.entries(
            from: displays, names: DesktopList.names(from: context.settings.value(SpacesSettings.names)))
        // Whether clicking one does anything.
        model.canSwitch = environment.keys.isAllowed()
    }

    // MARK: Renaming

    /// Renames a desktop.
    /// - Parameters:
    ///   - entry: The desktop.
    ///   - name: Its new name; empty goes back to its number.
    func rename(_ entry: DesktopEntry, to name: String) {
        // Not editing any more.
        model.editing = nil
        // Saved; the setting's observer redraws the tab.
        context.settings[SpacesSettings.names] = DesktopList.renaming(
            entry.id, to: name, in: context.settings[SpacesSettings.names])
    }

    // MARK: Switching

    /// Goes one Space left or right on the display with the pointer.
    /// - Parameter offset: Left (-1) or right (1).
    func step(by offset: Int) {
        // The system's shortcut for that way.
        let shortcuts = environment.shortcuts()
        // Pressed once, if it's on.
        follow((offset < 0 ? shortcuts.previous : shortcuts.next).map { .press($0, times: 1) } ?? .unreachable)
    }

    /// Goes to a desktop.
    /// - Parameters:
    ///   - entry: The desktop.
    ///   - closesIsland: Whether to get out of the way first.
    func go(to entry: DesktopEntry, closesIsland: Bool) {
        // The display the arrows act on; with one display it's always the first.
        let active = environment.activeDisplay().flatMap { uuid in displays.firstIndex { $0.display == uuid } } ?? 0
        // The way there.
        let route = SpaceRoute.to(
            entry, in: model.entries, shortcuts: environment.shortcuts(), activeDisplay: active)
        // Out of the way.
        if closesIsland { context.closeIsland() }
        // Go.
        follow(route)
    }

    /// Follows a route.
    /// - Parameter route: The way there.
    private func follow(_ route: SpaceRoute) {
        // By kind.
        switch route {
        // Nothing to do.
        case .arrived: return
        // No shortcut gets there.
        case .unreachable:
            // Say which switch is missing.
            context.showPopup(
                IslandPopup(
                    systemImage: "keyboard",
                    title: String(
                        localized: "Turn on the desktop shortcuts in System Settings → Keyboard", bundle: .texts),
                    duration: 3))
        // Press it.
        case .press(let combination, let times):
            // Needs Accessibility.
            guard environment.keys.isAllowed() else {
                // Say so.
                return context.showPopup(
                    IslandPopup(
                        systemImage: "lock.fill",
                        title: String(localized: "Switching desktops needs Accessibility", bundle: .texts)))
            }
            // One route at a time.
            switching?.cancel()
            // Off the main thread.
            switching = Task { [keys = environment.keys, pause = environment.pause] in
                // Each press.
                for index in 0..<times {
                    // Stopped, or another desktop was chosen.
                    guard !Task.isCancelled else { return }
                    // Once.
                    await keys.press(combination)
                    // Let the animation start before the next one.
                    if index < times - 1 { try? await Task.sleep(for: pause) }
                }
            }
        }
    }

    /// Every desktop, and one to each side, as commands.
    private func commands() -> [IslandCommand] {
        // Left and right.
        [
            IslandCommand(
                id: "spaces.previous", title: String(localized: "Previous Desktop", bundle: .texts),
                systemImage: "arrow.left.square", keywords: ["space", "desktop"]
            ) { [weak self] in self?.step(by: -1) },
            // The other way.
            IslandCommand(
                id: "spaces.next", title: String(localized: "Next Desktop", bundle: .texts),
                systemImage: "arrow.right.square", keywords: ["space", "desktop"]
            ) { [weak self] in self?.step(by: 1) },
        ]
            // Each desktop.
            + model.entries.map { entry in
                // By its name.
                IslandCommand(
                    id: "spaces.\(entry.id)", title: String(localized: "Go to \(entry.title)", bundle: .texts),
                    systemImage: "squares.leading.rectangle", keywords: ["space", "desktop"]
                ) { [weak self] in self?.go(to: entry, closesIsland: false) }
            }
    }

    /// The UUID of the display with the pointer, as the window server names displays.
    static func displayUnderPointer() -> String? {
        // The screen with the pointer.
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
        // Its UUID.
        guard let display = screen?.displayID,
            let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue()
        else { return nil }
        // As text.
        return CFUUIDCreateString(nil, uuid) as String?
    }
}
