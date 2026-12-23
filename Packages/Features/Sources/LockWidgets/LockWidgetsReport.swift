// Foundation provides dates and the system version.
import Foundation
// NotchKit provides the settings and the data.
import NotchKit
// SystemBridge says whether the lock screen can be reached.
import SystemBridge

/// A text the user can copy into a bug report when the lock screen stays empty. It says what's on and
/// what's there, and never what's in it: no titles, places, names or lyrics.
enum LockWidgetsReport {
    /// What happened the last time the Mac was locked.
    struct Showing: Equatable {
        /// When the widgets were put up.
        var shown: Date
        /// How many windows that took.
        var windows: Int
    }

    /// Writes the report. It's in English, because it's for whoever reads the bug report.
    /// - Parameters:
    ///   - settings: The settings.
    ///   - glances: What features offer.
    ///   - availability: Whether the lock screen can be reached.
    ///   - screens: The screens' sizes, the main one first.
    ///   - last: What happened the last time.
    ///   - now: The time.
    ///   - version: The app's version.
    @MainActor
    static func text(
        settings: SettingsStore, glances: GlanceCenter, availability: BridgeAvailability, screens: [CGSize],
        last: Showing?, now: Date = Date(),
        version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    ) -> String {
        // What there is to show.
        let data = LockWidgetsData(glances, now: now, isPreview: false)
        // Which cards are on.
        let shown = LockWidgetsSettings.shownCards(in: settings)
        // Line by line.
        var lines = [
            "BetterNotchOut lock screen report",
            "App \(version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Lock screen access: \(String(describing: availability))",
            "Screens: " + screens.map { "\(Int($0.width))x\(Int($0.height))" }.joined(separator: ", "),
            "Last shown: " + (last.map { "\($0.shown.formatted(.iso8601)), \($0.windows) windows" } ?? "never"),
            "Layout: \(settings[LockWidgetsSettings.layout].rawValue), "
                + "\(settings[LockWidgetsSettings.density].rawValue), \(settings[LockWidgetsSettings.side].rawValue), "
                + "height \(Int(settings[LockWidgetsSettings.height] * 100))%",
            "Background: \(settings[LockWidgetsSettings.plate].rawValue), "
                + "cover \(settings[LockWidgetsSettings.artwork].rawValue)",
            "Lyrics: "
                + (settings[LockWidgetsSettings.lyrics] ? "on, \(data.music?.lyrics.count ?? 0) lines now" : "off"),
            "Titles: \(settings[LockWidgetsSettings.showsTitles] ? "shown" : "hidden")",
        ]
        // Each card.
        for kind in LockWidgetsSettings.allCards {
            // On or off, whether its feature runs, and whether there's anything to show.
            let state = [
                shown.contains(kind) ? "on" : "off", glances.isOffered(kind) ? "feature on" : "feature off",
                data.has(kind) ? "has something to show" : "nothing to show",
            ]
            // One line.
            lines.append("Card \(kind.rawValue): \(state.joined(separator: ", "))")
        }
        // Joined.
        return lines.joined(separator: "\n")
    }
}
