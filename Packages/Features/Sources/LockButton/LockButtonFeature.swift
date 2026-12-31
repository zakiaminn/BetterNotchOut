// NotchKit provides the feature protocol, header buttons and commands.
import NotchKit
// SystemBridge locks the screen.
import SystemBridge

/// A lock in the island's header: click to lock the Mac, hold to turn the display off (SYS-15).
@MainActor
final class LockButtonFeature: Feature {
    /// Stable key.
    static let id: FeatureID = "lockButton"
    /// Its place in Settings.
    static let group: FeatureGroup = .lockScreen
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Lock Button", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Click to lock your Mac. Hold to turn the display off.", bundle: .texts)
    }
    /// The button that starts it. Nothing else on the island shows that it's there.
    static let startButton: StartButton? = .once("lock")

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Locks the screen.
    private let screen: any ScreenLocking

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real screen.
        self.init(context: context, screen: ScreenLockBridge.shared)
    }

    /// Creates the feature with its lock (tests pass one that only counts).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - screen: Locks the screen.
    init(context: FeatureContext, screen: any ScreenLocking) {
        // Kept.
        self.context = context
        // Kept.
        self.screen = screen
    }

    /// Adds the button and the two commands.
    func start() async throws {
        // Click to lock, hold for the display.
        context.addHeaderButton(
            IslandHeaderButton(
                id: "lock", title: String(localized: "Lock Screen", bundle: .texts), systemImage: "lock",
                holdAction: { [weak self] _ in self?.sleepDisplay() }, action: { [weak self] _ in self?.lock() }))
        // The same from the palette and everywhere else commands go.
        context.addCommands { [weak self] in
            // Both.
            [
                IslandCommand(
                    id: "lockButton.lock", title: String(localized: "Lock Screen", bundle: .texts),
                    systemImage: "lock", keywords: ["lock", "password", "away"]
                ) { self?.lock() },
                IslandCommand(
                    id: "lockButton.sleepDisplay", title: String(localized: "Turn Display Off", bundle: .texts),
                    systemImage: "display", keywords: ["sleep", "screen", "dark"]
                ) { self?.sleepDisplay() },
            ]
        }
        // Note the start.
        context.logger.info("lock button started")
    }

    /// Removes the button and the commands.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Note the stop.
        context.logger.info("lock button stopped")
    }

    /// Locks the Mac.
    private func lock() {
        // In the background.
        context.resources.task { [weak self, screen] in
            // Locked.
            if await screen.lock() { return }
            // A macOS that changed how it works.
            self?.say(String(localized: "Couldn't lock the screen", bundle: .texts))
        }
    }

    /// Turns the display off; the Mac keeps running.
    private func sleepDisplay() {
        // In the background.
        context.resources.task { [weak self, screen] in
            // Dark.
            if await screen.sleepDisplay() { return }
            // Say so.
            self?.say(String(localized: "Couldn't turn the display off", bundle: .texts))
        }
    }

    /// Shows a warning.
    /// - Parameter text: The warning.
    private func say(_ text: String) {
        // Briefly.
        context.showPopup(IslandPopup(systemImage: "exclamationmark.triangle", title: text, duration: 3))
    }

    /// The page: the switch is all there is.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The page.
        SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "lock",
            order: FeatureSettingsPages.order, rows: [context.enabledRow()])
    }
}
