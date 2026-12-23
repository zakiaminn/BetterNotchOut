// AppKit plays sounds.
import AppKit
// NotchKit provides the setting types and kinds of news.
import NotchKit

/// The sound for a kind of news.
enum AlertSound: Equatable, Sendable, SettingValue {
    /// No sound.
    case none
    /// One of macOS's own, by name.
    case system(String)
    /// An audio file of the user's.
    case file(String)

    /// The words it's stored with.
    private static let systemPrefix = "system:"
    /// The words a file is stored with.
    private static let filePrefix = "file:"

    /// Writes it as text.
    func write(to defaults: UserDefaults, key: String) {
        // One line.
        defaults.set(text, forKey: key)
    }

    /// As text.
    var text: String {
        // Each kind.
        switch self {
        // Nothing.
        case .none: "none"
        // By name.
        case .system(let name): Self.systemPrefix + name
        // By path.
        case .file(let path): Self.filePrefix + path
        }
    }

    /// Reads the stored text.
    static func read(from defaults: UserDefaults, key: String) -> AlertSound? {
        // Text that makes sense.
        defaults.string(forKey: key).flatMap(AlertSound.init(text:))
    }

    /// Reads the text.
    /// - Parameter text: "none", "system:Glass" or "file:/path".
    init?(text: String) {
        // One of macOS's, without a path in its name.
        if text.hasPrefix(Self.systemPrefix), !text.contains("/") {
            // By name.
            self = .system(String(text.dropFirst(Self.systemPrefix.count)))
        } else if text.hasPrefix(Self.filePrefix) {
            // By path.
            self = .file(String(text.dropFirst(Self.filePrefix.count)))
        } else if text == "none" {
            // Nothing.
            self = .none
        } else {
            // Something else.
            return nil
        }
    }

    /// The names of macOS's own sounds.
    static let systemNames: [String] = {
        // Where they are.
        let files = (try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/Sounds")) ?? []
        // Without the extension, in order.
        return files.map { ($0 as NSString).deletingPathExtension }.sorted()
    }()
}

/// The settings for alert sounds (NOTI-07).
enum AlertSoundsSettings {
    /// The sound for a kind of news.
    /// - Parameter kind: The kind.
    static func sound(for kind: AlertKind) -> SettingKey<AlertSound> {
        // One key each.
        SettingKey("alertSounds.\(kind.rawValue)", default: standard(for: kind))
    }

    /// How loud, from 0 to 1.
    static let volume = SettingKey<Double>("alertSounds.volume", default: 0.6)
    /// Silent while a Focus is on (needs Full Disk Access).
    static let quietInFocus = SettingKey<Bool>("alertSounds.quietInFocus", default: true)

    /// What each kind sounds like at first.
    /// - Parameter kind: The kind.
    static func standard(for kind: AlertKind) -> AlertSound {
        // Different, short and quiet ones.
        switch kind {
        // The calling app rings by itself.
        case .calls: .none
        // A message.
        case .messages: .system("Glass")
        // Take a break.
        case .breaks: .system("Purr")
        // Low battery.
        case .battery: .system("Submarine")
        // A file is there.
        case .files: .system("Hero")
        // Plugged in or out.
        case .devices: .system("Tink")
        // Updates can wait.
        case .updates: .none
        // Money.
        case .money: .system("Ping")
        // A camera is on.
        case .camera: .system("Funk")
        // From a link or program.
        case .links: .system("Pop")
        // An agent wants something.
        case .agents: .system("Blow")
        // Work is done.
        case .builds: .system("Hero")
        // The rest.
        case .other: .system("Pop")
        }
    }

    /// What a kind of news is called.
    /// - Parameter kind: The kind.
    static func name(of kind: AlertKind) -> String {
        // Each one.
        switch kind {
        // Calls.
        case .calls: String(localized: "Calls", bundle: .module)
        // Messages.
        case .messages: String(localized: "Messages", bundle: .module)
        // Breaks.
        case .breaks: String(localized: "Break reminders", bundle: .module)
        // Batteries.
        case .battery: String(localized: "Accessory batteries", bundle: .module)
        // Files.
        case .files: String(localized: "Downloads and received files", bundle: .module)
        // Devices.
        case .devices: String(localized: "USB devices and drives", bundle: .module)
        // Updates.
        case .updates: String(localized: "App updates", bundle: .module)
        // Money.
        case .money: String(localized: "Sales and stock alerts", bundle: .module)
        // Cameras.
        case .camera: String(localized: "Camera turned on", bundle: .module)
        // Links.
        case .links: String(localized: "Links, Shortcuts and programs", bundle: .module)
        // Agents.
        case .agents: String(localized: "Coding agents and their limits", bundle: .module)
        // Commands and builds.
        case .builds: String(localized: "Finished commands and builds", bundle: .module)
        // The rest.
        case .other: String(localized: "Everything else", bundle: .module)
        }
    }
}

/// Plays alert sounds.
@MainActor
protocol AlertSoundPlaying: AnyObject {
    /// Plays a sound in place of one still playing.
    /// - Parameters:
    ///   - sound: The sound.
    ///   - volume: From 0 to 1.
    func play(_ sound: AlertSound, volume: Double)
    /// Stops the sound.
    func stop()
}

/// Plays through macOS's sound player, which needs no audio engine kept running.
@MainActor
final class SystemAlertSoundPlayer: AlertSoundPlaying {
    /// The longest a sound plays; a song as an alert stops after this.
    private static let limit: Duration = .seconds(8)

    /// The sound that's playing.
    private var playing: NSSound?
    /// Stops a long one.
    private var ending: Task<Void, Never>?

    /// Creates a silent player.
    init() {}

    /// Plays a sound in place of one still playing.
    func play(_ sound: AlertSound, volume: Double) {
        // One at a time.
        stop()
        // What to play; a missing file is silent.
        let found: NSSound? =
            switch sound {
            // Nothing.
            case .none: nil
            // Its own copy, because the shared one's volume would change for everyone.
            case .system(let name): NSSound(named: name)?.copy() as? NSSound
            // Read while it plays.
            case .file(let path): NSSound(contentsOfFile: path, byReference: true)
            }
        // Something.
        guard let found else { return }
        // How loud.
        found.volume = Float(min(max(volume, 0), 1))
        // Kept while it plays.
        playing = found
        // Started.
        found.play()
        // Not forever, and let go of afterwards.
        ending = Task { [weak self] in
            // Its length, or the limit.
            try? await Task.sleep(for: min(.seconds(found.duration + 0.2), Self.limit))
            // Another one plays.
            guard !Task.isCancelled else { return }
            // Done.
            self?.stop()
        }
    }

    /// Stops the sound.
    func stop() {
        // Nothing to end.
        ending?.cancel()
        // Forgotten.
        ending = nil
        // Silent.
        playing?.stop()
        // Let go.
        playing = nil
    }
}
