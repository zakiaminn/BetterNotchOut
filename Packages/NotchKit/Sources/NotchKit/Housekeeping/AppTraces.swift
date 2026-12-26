// Foundation provides string handling.
import Foundation

/// One file or folder the app keeps in its own folder in Application Support.
public struct AppFileTrace: Equatable, Sendable {
    /// What a file is for, which decides who may delete or copy it.
    public enum Kind: Sendable {
        /// Something the user made or arranged: part of an exported backup.
        case choice
        /// What a feature noted over time. It can't be made again.
        case history
        /// Downloaded or worked out, and made again when it's needed.
        case cache
        /// Belongs to a change in another program's file, which has to be undone before this goes.
        case hook
    }

    /// The path inside the app's folder. A folder stands for everything in it.
    public let path: String
    /// What it's for.
    public let kind: Kind

    /// Describes a file.
    /// - Parameters:
    ///   - path: The path inside the app's folder.
    ///   - kind: What it's for.
    public init(_ path: String, _ kind: Kind) {
        // Kept.
        self.path = path
        // Kept.
        self.kind = kind
    }
}

/// Everything the app leaves on a Mac: its files, its settings and its Keychain entries.
///
/// Backup, reset, clearing the cache and uninstalling all read this list, and `AppTracesTests` compares it
/// with the source, so a feature that starts writing somewhere new can't be forgotten here.
/// `docs/adr/0011` has the same list in words, with what macOS keeps for the app.
public enum AppTraces {
    /// What's in the app's own folder.
    public static let files: [AppFileTrace] = [
        // Keys, clicks and focus per day.
        AppFileTrace("activity/history.json", .history),
        // Tokens per half hour, read from the agents' logs, which the agents delete after a while.
        AppFileTrace("aiUsage/usage.json", .history),
        // Which limits were already warned about.
        AppFileTrace("aiUsage/warnings.json", .history),
        // The agents' script, its socket, standing approvals and the backups of their settings.
        AppFileTrace("agents", .hook),
        // The shell's script, its socket and the backup of .zshrc.
        AppFileTrace("longCommands", .hook),
        // Clipboard history and saved lists.
        AppFileTrace("Clipboard", .history),
        // The pets.
        AppFileTrace("desktopPet/pets.json", .choice),
        // The desktop widgets and where they are.
        AppFileTrace("desktopWidgets/widgets.json", .choice),
        // macOS's reports about crashes of this app.
        AppFileTrace("feedback", .history),
        // The language in use, unpacked.
        AppFileTrace("languages", .cache),
        // Bytes per day.
        AppFileTrace("networkHistory/traffic.json", .history),
        // Exchange rates.
        AppFileTrace("palette/rates.json", .cache),
        // Minutes per app and day.
        AppFileTrace("screenTime/usage.json", .history),
        // The last few screenshots' places.
        AppFileTrace("screenshots/recent.json", .history),
        // What this Mac last knew about the synced settings.
        AppFileTrace("settingsSync/state.json", .history),
        // Copies of files on the shelf, and their list.
        AppFileTrace("Shelf", .history),
        // Songs that were identified.
        AppFileTrace("songID/library.json", .history),
        // The teleprompter's script.
        AppFileTrace("teleprompter/script.json", .choice),
        // Totals per month.
        AppFileTrace("yearInReview/months.json", .history),
    ]

    /// Names of Keychain entries, or how they begin. All of them are filed under the app's own service.
    public static let secrets: [String] = [
        "aiUsage.", "calendar.caldav.", "calendar.ics.", "localAPI.", "nowPlaying.spotify.",
        "nowPlaying.youTubeMusic.", "reminders.todoist.", "sales.", "screenText.anthropic", "songID.acoustID",
        "stocks.finnhub",
    ]

    /// How the names of our settings begin: everything before the first dot.
    public static let settingAreas: Set<String> = [
        "activities", "activity", "airPods", "alertSounds", "app", "appUpdates", "bannerPosition", "battery", "beh",
        "breaks", "SystemBridge", "calculator", "calendar", "calls", "cameraGuard", "cameraMirror", "capture",
        "chargeLimit", "clipboard", "colorPicker", "cursorEffects", "debug", "desktopPet", "desktopWidgets",
        "deviceBatteries", "dictation", "display", "displays", "downloads", "drives", "edgeSliders", "emoji",
        "extraBrightness", "faceUnlock", "fans", "feature", "feedback", "focusModes", "focusSounds", "greeting",
        "header", "home", "homecontrols", "huds", "hyperKey", "island", "keepAwake", "keyboardCleaner", "keystrokes",
        "knock", "language", "launcher",
        "lidAwake", "localAPI", "lockScreen", "lockWidgets", "look", "meetingCalls", "menuBarIcons", "messageReply",
        "micMute", "notchIcons", "notifications", "nowPlaying", "obsidian", "palette", "ports", "quickactions",
        "quickmessage", "quicknotes", "quicksearch", "quietPopups", "reminders", "sales", "savedlinks",
        "screenRecorder", "screenText", "screenTime", "screenshots", "settings", "settingsSync", "shelf", "shortcuts",
        "smoothScrolling", "songID", "spaces", "stocks", "systemMonitor", "tabs", "teleprompter", "textActions",
        "timer", "tips", "todo", "translate", "typingSounds", "updates", "usbDevices", "weather", "welcome",
        "windowGrab", "windowSnapping", "windowSwitcher", "worldclock", "yearInReview",
    ]

    /// How the shortcut library names what it stores.
    public static let shortcutPrefix = "KeyboardShortcuts_"

    /// Settings that a backup leaves out: they describe this very moment on this Mac, or they stand for a
    /// change that the user has to allow in person (a password, another program's files, an open port).
    static let neverCopied: Set<String> = [
        "feature.faceUnlock.enabled", "feature.agents.enabled", "feature.longCommands.enabled",
        "feature.localAPI.enabled", "localAPI.tokenDate", "chargeLimit.keeper", "calls.isMutedForCall",
        "micMute.savedVolumes", "app.onlyFeature", "appUpdates.lastCheck", "tabs.lastUsed", "settings.schemaVersion",
        "calendar.island.dismissed", "notifications.removed",
    ]
    /// Whole areas a backup leaves out.
    static let neverCopiedAreas: Set<String> = [
        "faceUnlock", "debug", "SystemBridge", "settingsSync", "welcome",
    ]

    /// Settings that stay on their Mac when settings are synced: displays, folders, calendars and hardware
    /// differ from one Mac to the next. A backup file has them.
    static let perMac: Set<String> = [
        "obsidian.notePath", "obsidian.vaultPath", "capture.folder", "shelf.customOutputPath", "shelf.autoAddFolders",
        "typingSounds.customFile", "calendar.hiddenCalendars", "calendar.defaultCalendar", "reminders.list",
        "desktopPet.display", "desktopPet.place", "desktopPet.isOut", "quicknotes.draft", "feature.chargeLimit.enabled",
        "feature.fans.enabled", "feature.lidAwake.enabled", "feature.lowPower.enabled", "feature.terminal.app",
    ]
    /// Whole areas that stay on their Mac.
    static let perMacAreas: Set<String> = ["display", "displays", "chargeLimit", "fans", "lidAwake"]

    /// Settings that hold what the user made or added, and not how something works. "Restore Defaults" leaves
    /// them alone; only a reset deletes them.
    static let content: Set<String> = [
        "todo.items", "quicknotes.draft", "savedlinks.links", "launcher.items", "quickactions.actions",
        "homecontrols.controls", "stocks.symbols", "stocks.alerts", "stocks.logoDomains", "worldclock.cities",
        "calendar.subscriptions", "calendar.caldavAccounts", "sales.stores", "feature.aiUsage.accounts",
        "timer.pomodoro.stats", "calculator.history", "palette.history", "quicksearch.customEngines",
        "windowSnapping.zones", "spaces.names", "colorPicker.recent", "emoji.recent", "obsidian.vaultPath",
        "obsidian.notePath", "focusModes.shortcuts",
    ]

    /// Everything before a setting's first dot.
    /// - Parameter name: The setting's name.
    static func area(of name: String) -> String {
        // "tabs.size.home.width" is in "tabs".
        String(name.prefix { $0 != "." })
    }

    /// Whether a stored value is one of the app's own settings, and not something macOS keeps with them.
    /// - Parameter name: The value's name.
    public static func isOurs(_ name: String) -> Bool {
        // Shortcuts have a name of their own kind; everything else has a dot after its area.
        name.hasPrefix(shortcutPrefix) || (name.contains(".") && settingAreas.contains(area(of: name)))
    }

    /// Whether "Restore Defaults" may put a setting back to its standard.
    /// - Parameter name: The setting's name.
    static func isRestorable(_ name: String) -> Bool {
        // A feature stays on or off.
        let isSwitch = name.hasPrefix("feature.") && name.hasSuffix(".enabled")
        // Ours, and neither something the user added nor a note about this very moment.
        return isOurs(name) && !isSwitch && !content.contains(name) && !neverCopied.contains(name)
    }

    /// Whether a setting goes into a backup file.
    /// - Parameter name: The setting's name.
    public static func isCopied(_ name: String) -> Bool {
        // Ours, and nothing that's only true here and now.
        isOurs(name) && !neverCopied.contains(name) && !neverCopiedAreas.contains(area(of: name))
    }

    /// Whether a setting is shared between the user's Macs.
    /// - Parameter name: The setting's name.
    public static func isSynced(_ name: String) -> Bool {
        // In a backup, and not about this one Mac.
        isCopied(name) && !perMac.contains(name) && !perMacAreas.contains(area(of: name))
    }
}
