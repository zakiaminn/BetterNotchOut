// AppKit provides the panel that picks a sound file.
import AppKit
// NotchKit provides the Feature protocol and settings.
import NotchKit
// SwiftUI provides the settings rows.
import SwiftUI
// UniformTypeIdentifiers names audio files.
import UniformTypeIdentifiers

/// Plays a sound of its own for each kind of news on the island (NOTI-07).
@MainActor
final class AlertSoundsFeature: Feature {
    /// Stable key; also names its settings (`alertSounds.*`).
    static let id: FeatureID = "alertSounds"
    /// Its place in Settings.
    static let group: FeatureGroup = .notifications
    /// The name in Settings.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Alert Sounds", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "A different sound for each kind of news on the island.", bundle: .texts)
    }
    /// How soon the same kind may sound again.
    static let pause: TimeInterval = 1

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Plays the sounds.
    private let player: any AlertSoundPlaying
    /// Whether a Focus is on.
    private let focus: SystemFocus
    /// Where the Focus database is.
    private let directory: URL
    /// The time.
    private let now: @MainActor () -> Date
    /// When each kind sounded last.
    private var last: [AlertKind: Date] = [:]

    /// Creates the feature with the real player.
    /// - Parameter context: The feature's services.
    convenience init(context: FeatureContext) {
        // Real sounds.
        self.init(
            context: context, player: SystemAlertSoundPlayer(), focus: .shared, directory: FocusDatabase.directory)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's services.
    ///   - player: Plays the sounds.
    ///   - focus: Whether a Focus is on.
    ///   - directory: Where the Focus database is.
    ///   - now: The time.
    init(
        context: FeatureContext, player: any AlertSoundPlaying, focus: SystemFocus, directory: URL,
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        // Kept.
        self.context = context
        // Kept.
        self.player = player
        // Kept.
        self.focus = focus
        // Kept.
        self.directory = directory
        // Kept.
        self.now = now
    }

    /// Listens for news.
    func start() async throws {
        // Every kind.
        context.onAlertSound { [weak self] kind in self?.play(kind) }
        // Know about a Focus where that's allowed; elsewhere sounds just play.
        context.whileGranted([.fullDiskAccess]) { [context, focus, directory] in
            // Until it's taken back.
            [context.resources.own(focus.follow(directory: directory))]
        }
        // Noted.
        context.logger.info("alert sounds started")
    }

    /// Silence.
    func stop() async {
        // No more news.
        context.resources.releaseAll()
        // Nor sound.
        player.stop()
        // Forgotten.
        last = [:]
        // Noted.
        context.logger.info("alert sounds stopped")
    }

    /// Plays the sound for a kind of news.
    /// - Parameter kind: The kind.
    private func play(_ kind: AlertKind) {
        // The user's settings.
        let settings = context.settings
        // Quiet now.
        if settings[AlertSoundsSettings.quietInFocus], focus.wantsQuiet { return }
        // Several at once sound like one.
        if let last = last[kind], now().timeIntervalSince(last) < Self.pause { return }
        // Remembered.
        last[kind] = now()
        // Heard.
        player.play(settings[AlertSoundsSettings.sound(for: kind)], volume: settings[AlertSoundsSettings.volume])
    }

    /// The page: a sound per kind, how loud, and when not.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The headings.
        let sounds = String(localized: "Sounds", bundle: .texts)
        // When and how loud.
        let playing = String(localized: "Playing", bundle: .texts)
        // One player for every preview on the page.
        let preview = SystemAlertSoundPlayer()
        // What nearly everybody hears; the others wait under "More options".
        let common: Set<AlertKind> = [.calls, .messages, .breaks]
        // A row per kind.
        let rows = AlertKind.allCases.map { kind in
            // Its name.
            let title = AlertSoundsSettings.name(of: kind)
            // The row.
            return SettingsRow(
                id: kind.rawValue, title: title, section: sounds, keywords: ["sound", "alert", title],
                isMore: !common.contains(kind)
            ) {
                // The choice.
                AlertSoundRow(settings: settings, kind: kind, title: title, preview: preview)
            }
        }
        // The names of the last two.
        let volume = String(localized: "Volume", bundle: .texts)
        // Quiet.
        let quiet = String(localized: "Quiet while a Focus is on", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName,
            systemImage: "speaker.badge.exclamationmark",
            order: FeatureSettingsPages.order,
            rows: [context.enabledRow()] + rows + [
                // How loud.
                SettingsRow(id: "volume", title: volume, section: playing, keywords: ["volume", "loud"]) {
                    // A slider.
                    Slider(value: settings.binding(AlertSoundsSettings.volume), in: 0...1) { Text(verbatim: volume) }
                },
                // When not.
                SettingsRow(id: "quietInFocus", title: quiet, section: playing, keywords: ["focus", "quiet"]) {
                    // With what it needs.
                    SettingToggleRow(
                        settings: settings, key: AlertSoundsSettings.quietInFocus, title: quiet,
                        detail: String(localized: "Needs Full Disk Access to know when one is on.", bundle: .texts))
                },
            ]
                + context.permissionRows(
                    [.fullDiskAccess], section: String(localized: "Permission", bundle: .texts)))
    }
}

/// Picks the sound for one kind of news and plays it.
struct AlertSoundRow: View {
    /// Where the choice is kept.
    let settings: SettingsStore
    /// The kind.
    let kind: AlertKind
    /// Its name.
    let title: String
    /// Plays the choice.
    let preview: any AlertSoundPlaying

    /// A menu.
    var body: some View {
        // The choice.
        let key = AlertSoundsSettings.sound(for: kind)
        // What's chosen.
        let chosen = settings[key]
        // Choosing plays it.
        let choice = Binding<String>(
            get: { chosen.text },
            set: { text in
                // Ask for a file, or take the choice.
                if text == Self.pickFile { chooseFile() } else if let sound = AlertSound(text: text) { choose(sound) }
            })
        // The menu.
        Picker(selection: choice) {
            // Silent.
            Text("None", bundle: .texts).tag(AlertSound.none.text)
            // macOS's.
            ForEach(AlertSound.systemNames, id: \.self) { name in
                // By name.
                Text(verbatim: name).tag(AlertSound.system(name).text)
            }
            // The user's own, once there is one.
            if case .file(let path) = chosen {
                // Its name.
                Text(verbatim: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent).tag(chosen.text)
            }
            // Another one.
            Text("Choose a file…", bundle: .texts).tag(Self.pickFile)
        } label: {
            // The kind.
            Text(verbatim: title)
        }
    }

    /// The menu item that asks for a file.
    private static let pickFile = "pick"

    /// Stores and plays a sound.
    /// - Parameter sound: The sound.
    private func choose(_ sound: AlertSound) {
        // Stored.
        settings[AlertSoundsSettings.sound(for: kind)] = sound
        // Heard.
        preview.play(sound, volume: settings[AlertSoundsSettings.volume])
    }

    /// Asks for an audio file.
    private func chooseFile() {
        // A standard open panel.
        let panel = NSOpenPanel()
        // Audio only.
        panel.allowedContentTypes = [.audio]
        // Cancelled: nothing changes.
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // This one.
        choose(.file(url.path))
    }
}
