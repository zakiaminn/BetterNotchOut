// AppKit provides the pointer and the running apps.
import AppKit
// NotchKit provides the feature protocol, shortcuts and commands.
import NotchKit
// SystemBridge moves menu bar icons.
import SystemBridge

/// The Hide Menu Bar Icons feature's settings.
enum MenuBarIconsSettings {
    /// Show hidden icons when the pointer rests on the arrow.
    static let revealsOnHover = SettingKey<Bool>("menuBarIcons.revealsOnHover", default: false)
    /// Seconds until icons hide again; 0 for never.
    static let hidesAfter = SettingKey<Double>("menuBarIcons.hidesAfter", default: 10)
    /// A second line whose icons only show with ⌥.
    static let hasAlwaysHidden = SettingKey<Bool>("menuBarIcons.hasAlwaysHidden", default: false)
    /// Apps whose icons stay visible.
    static let alwaysShown = SettingKey<[String]>("menuBarIcons.alwaysShown", default: [])
}

/// Hides menu bar icons behind an arrow (SYS-13).
///
/// The user ⌘-drags icons across the line next to the arrow, the way macOS lets everyone arrange
/// them. Nothing is hidden until a few seconds after the feature starts, so the arrow is seen first.
@MainActor
final class MenuBarIconsFeature: Feature {
    /// Stable key; also names its settings (`menuBarIcons.*`).
    static let id: FeatureID = "menuBarIcons"
    /// Its place in Settings.
    static let group: FeatureGroup = .windows
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Hide Menu Bar Icons", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Tuck menu bar icons behind an arrow and show them when you need them.", bundle: .texts)
    }
    /// Shows or hides the icons; no keys until the user records some.
    static let shortcut = FeatureShortcut(id, "toggle")
    /// How long the pointer rests on the arrow before it counts.
    static let hoverDelay: Duration = .milliseconds(200)

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The arrow and the lines.
    private let dividers: any MenuBarDividing
    /// Moves icons.
    private let icons: any MenuBarIconControlling
    /// Whether the pointer is in the menu bar, where somebody may be about to click an icon.
    private let isPointerInMenuBar: @MainActor () -> Bool
    /// The process IDs of some apps.
    private let processes: @MainActor ([String]) -> [pid_t]
    /// How much is shown now.
    private(set) var reveal: MenuBarReveal = .shown
    /// The clock until icons hide again.
    private var hideToken: ResourceLedger.Token?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real menu bar.
        self.init(
            context: context, dividers: MenuBarDividers.inMenuBar(), icons: MenuBarIconsBridge.shared,
            isPointerInMenuBar: {
                // Where it is.
                let pointer = NSEvent.mouseLocation
                // On a screen, above everything windows may use.
                return NSScreen.screens.contains { screen in
                    // Between the top and the menu bar's lower edge.
                    NSMouseInRect(pointer, screen.frame, false) && pointer.y >= screen.visibleFrame.maxY
                }
            },
            processes: { bundleIDs in
                // Every copy that's running.
                bundleIDs.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
                    .map(\.processIdentifier)
            })
    }

    /// Creates the feature with its parts (tests pass doubles).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - dividers: The arrow and the lines.
    ///   - icons: Moves icons.
    ///   - isPointerInMenuBar: Whether the pointer is in the menu bar.
    ///   - processes: The process IDs of some apps.
    init(
        context: FeatureContext, dividers: any MenuBarDividing, icons: any MenuBarIconControlling,
        isPointerInMenuBar: @escaping @MainActor () -> Bool, processes: @escaping @MainActor ([String]) -> [pid_t]
    ) {
        // Kept.
        self.context = context
        // Kept.
        self.dividers = dividers
        // Kept.
        self.icons = icons
        // Kept.
        self.isPointerInMenuBar = isPointerInMenuBar
        // Kept.
        self.processes = processes
    }

    /// Puts the arrow and the line in the menu bar, with everything still showing.
    func start() async throws {
        // A click shows or hides; with ⌥ it shows everything.
        dividers.onClick = { [weak self] everything in self?.clicked(everything: everything) }
        // Resting on the arrow shows too, if wanted.
        dividers.onHover = { [weak self] in self?.hovered() }
        // Out of the menu bar with the feature.
        context.resources.track(.registration) { [dividers] in dividers.remove() }
        // In.
        dividers.install(alwaysHidden: context.settings[MenuBarIconsSettings.hasAlwaysHidden])
        // Still showing.
        show(.shown)
        // The second line comes and goes with its setting.
        context.onSettingChange(MenuBarIconsSettings.hasAlwaysHidden) { [weak self] wanted in
            // In or out.
            self?.dividers.install(alwaysHidden: wanted)
            // At the right width.
            self?.show(.shown)
        }
        // A new delay counts from now.
        context.onSettingChange(MenuBarIconsSettings.hidesAfter) { [weak self] _ in self?.armHiding() }
        // The keys.
        context.onShortcut(Self.shortcut) { [weak self] in self?.toggle() }
        // The same as commands.
        context.addCommands { [weak self] in self?.commands() ?? [] }
        // Note the start.
        context.logger.info("menu bar icons started")
    }

    /// Takes the arrow and the line out; every icon is back.
    func stop() async {
        // Nobody to tell.
        (dividers.onClick, dividers.onHover) = (nil, nil)
        // Everything.
        context.resources.releaseAll()
        // Forgotten.
        hideToken = nil
        // Note the stop.
        context.logger.info("menu bar icons stopped")
    }

    /// Shows what's hidden, or hides it again.
    func toggle() {
        // The other way round.
        if reveal == .hidden { show(.shown) } else { hide() }
    }

    /// Hides everything left of the line.
    func hide() {
        // With the line on the wrong side the arrow would go too, and nothing could bring it back.
        guard dividers.isInOrder else {
            // What to do.
            context.showPopup(
                IslandPopup(
                    systemImage: "menubar.arrow.up.rectangle",
                    title: String(localized: "Hold ⌘ and drag the line to the left of the arrow", bundle: .texts),
                    duration: 4))
            // Still showing.
            return
        }
        // Hidden.
        show(.hidden)
    }

    /// Moves the icons of the always-shown apps to the right of the arrow.
    func moveAlwaysShown() {
        // In the background; each icon takes a moment.
        context.resources.task { [weak self] in await self?.moveIcons() }
    }

    /// A click on the arrow.
    /// - Parameter everything: With ⌥ held.
    private func clicked(everything: Bool) {
        // With ⌥, the always-hidden ones too.
        if everything, context.settings[MenuBarIconsSettings.hasAlwaysHidden], reveal != .everything {
            // All of them.
            show(.everything)
        } else {
            // Show or hide.
            toggle()
        }
    }

    /// The pointer came onto the arrow.
    private func hovered() {
        // Only if wanted, and only to show.
        guard context.settings[MenuBarIconsSettings.revealsOnHover], reveal == .hidden else { return }
        // Not for a pointer that's just passing.
        context.resources.task { [weak self] in
            // A moment.
            try? await Task.sleep(for: Self.hoverDelay)
            // Still there.
            guard let self, !Task.isCancelled, self.reveal == .hidden, self.isPointerInMenuBar() else { return }
            // Shown.
            self.show(.shown)
        }
    }

    /// Shows or hides, and starts the clock.
    /// - Parameter reveal: How much is shown.
    private func show(_ reveal: MenuBarReveal) {
        // Remembered.
        self.reveal = reveal
        // In the menu bar.
        dividers.show(reveal)
        // Hidden again after a while.
        armHiding()
    }

    /// Starts the clock until icons hide again, or stops it.
    private func armHiding() {
        // The old clock.
        if let hideToken { context.resources.release(hideToken) }
        // Forgotten.
        hideToken = nil
        // How long; nothing to hide needs no clock.
        let seconds = context.settings[MenuBarIconsSettings.hidesAfter]
        // Never, or hidden already.
        guard seconds > 0, reveal != .hidden else { return }
        // Wait, and look again while the pointer is up there.
        hideToken = context.resources.repeating(every: seconds, leeway: 0.2) { [weak self] in
            // Somebody may be about to click an icon.
            guard let self, !self.isPointerInMenuBar() else { return }
            // Hidden, or asked to put the line right, once.
            if self.dividers.isInOrder { self.hide() }
        }
    }

    /// Moves the icons of the always-shown apps to the right of the arrow.
    private func moveIcons() async {
        // Whose.
        let running = processes(context.settings[MenuBarIconsSettings.alwaysShown])
        // Nobody's.
        guard !running.isEmpty else { return }
        // Only icons on screen can be dragged.
        show(.everything)
        // The menu bar needs a moment to lay itself out.
        try? await Task.sleep(for: .milliseconds(400))
        // Each icon once; every move shifts the others, so they're looked up again.
        for _ in 0..<32 {
            // Where the arrow is now.
            guard !Task.isCancelled, let arrow = dividers.arrowFrame,
                // The first one that's still left of it.
                let icon = await icons.icons(of: running).first(where: { $0.frame.midX < arrow.minX })
            else { break }
            // Just right of the arrow.
            guard await icons.move(icon, to: arrow.maxX + 2) else { break }
            // The menu bar slides into place.
            try? await Task.sleep(for: .milliseconds(250))
            // Still where it was: macOS won't move this one.
            if let place = await icons.icons(of: running).first(where: { $0.id == icon.id }), place == icon { break }
        }
        // As before.
        show(.shown)
    }

    /// What the palette offers.
    private func commands() -> [IslandCommand] {
        // Showing or hiding.
        let toggle = IslandCommand(
            id: "menuBarIcons.toggle",
            title: reveal == .hidden
                ? String(localized: "Show Hidden Menu Bar Icons", bundle: .texts)
                : String(localized: "Hide Menu Bar Icons", bundle: .texts),
            systemImage: "menubar.rectangle", keywords: ["menu bar", "icons", "status"]
        ) { [weak self] in self?.toggle() }
        // Only useful with apps on the list.
        guard !context.settings[MenuBarIconsSettings.alwaysShown].isEmpty else { return [toggle] }
        // Moving them.
        return [
            toggle,
            IslandCommand(
                id: "menuBarIcons.move",
                title: String(localized: "Move Always-Shown Icons Next to the Clock", bundle: .texts),
                systemImage: "menubar.arrow.up.rectangle", keywords: ["menu bar", "icons", "arrange"]
            ) { [weak self] in self?.moveAlwaysShown() },
        ]
    }

    /// The page: how icons come and go, and which apps stay.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Built in its own file.
        MenuBarIconsSettingsPage.make(context)
    }
}
