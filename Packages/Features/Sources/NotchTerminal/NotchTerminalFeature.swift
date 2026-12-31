// AppKit provides fonts.
import AppKit
// NotchKit provides the feature protocol.
import NotchKit

/// The feature's settings.
enum TerminalSettings {
    /// The font's family; empty picks one with icons, if there is one.
    static let font = SettingKey<String>("feature.terminal.font", default: "")
    /// The text's size in points.
    static let fontSize = SettingKey<Double>("feature.terminal.fontSize", default: 12)
    /// The colors.
    static let scheme = SettingKey<ColorScheme>("feature.terminal.scheme", default: .island)
    /// Whether ⌥ is the Meta key instead of typing characters.
    static let optionIsMeta = SettingKey<Bool>("feature.terminal.optionIsMeta", default: false)
    /// The app that opens the folder, by bundle ID.
    static let app = SettingKey<String>("feature.terminal.app", default: TerminalApps.known[0])

    /// The sizes that make sense.
    static let sizes = 8.0...24.0

    /// A size within the limits.
    /// - Parameter value: Any size.
    static func size(_ value: Double) -> Double {
        // Between both.
        min(max(value, sizes.lowerBound), sizes.upperBound)
    }
}

/// A terminal in the island: the user's own shell, with its colors, icons and history. Off by default.
///
/// The shell starts when the tab is first shown, keeps running while the island is closed and ends with the
/// app or when the feature is switched off.
@MainActor
final class NotchTerminalFeature: Feature {
    /// Stable key; also names its on/off setting.
    static let id: FeatureID = "terminal"
    /// Its place in Settings.
    static let group: FeatureGroup = .code
    /// Shown in Settings → Features.
    static var displayName: String {
        // What it is.
        String(localized: "Terminal", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // What it does.
        String(
            localized: "Your shell in the island. It keeps running while the island is closed.", bundle: .texts)
    }

    /// The tab's ID.
    static let tabID = "terminal.tab"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The terminal.
    let session: TerminalSession

    /// Stores the context and the user's own shell.
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // At home.
        self.init(context: context) { ShellLaunch(home: UserHome.directory.path) }
    }

    /// Stores the services; nothing starts until the tab is shown.
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - launch: How the shell is started.
    init(context: FeatureContext, launch: @escaping @MainActor () -> ShellLaunch) {
        // Kept.
        self.context = context
        // Without a shell.
        session = TerminalSession(settings: context.settings, launch: launch)
    }

    /// Adds the tab and the commands.
    func start() async throws {
        // ⌘W.
        session.onClose = { [weak self] in self?.context.closeIsland() }
        // The tab has every key while it's used: Esc belongs to the shell and its programs.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Terminal", bundle: .texts),
                systemImage: "apple.terminal", order: 94, preferredHeight: 280, takesAllKeys: true
            ) { [weak self, session] in
                // Its view.
                TerminalTab(session: session) { self?.openFolder() }
            })
        // For the palette and shortcuts.
        context.addCommands { [weak self] in
            // Just one.
            [
                // Ready to type.
                IslandCommand(
                    id: "terminal.open", title: String(localized: "Open Terminal", bundle: .texts),
                    systemImage: "apple.terminal", keywords: ["shell", "zsh", "console", "command line"]
                ) {
                    // With the keyboard.
                    self?.context.openTab(Self.tabID, takesTyping: true)
                }
            ]
        }
        // Looks follow the settings.
        context.onSettingChange(TerminalSettings.font) { [weak self] _ in self?.session.applySettings() }
        // Its size.
        context.onSettingChange(TerminalSettings.fontSize) { [weak self] _ in self?.session.applySettings() }
        // The colors.
        context.onSettingChange(TerminalSettings.scheme) { [weak self] _ in self?.session.applySettings() }
        // The keyboard.
        context.onSettingChange(TerminalSettings.optionIsMeta) { [weak self] _ in self?.session.applySettings() }
    }

    /// Ends the shell and removes the tab.
    func stop() async {
        // The shell and what it runs.
        session.stop()
        // The tab, commands and observers.
        context.resources.releaseAll()
    }

    /// Opens the shell's folder in the user's terminal app.
    private func openFolder() {
        // At home if there's no shell.
        TerminalApps.open(session.folder ?? UserHome.directory, in: context.settings[TerminalSettings.app])
        // Out of the way.
        context.closeIsland()
    }
}
