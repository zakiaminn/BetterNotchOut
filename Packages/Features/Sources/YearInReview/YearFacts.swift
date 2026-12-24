// Foundation provides number formats.
import Foundation
// NotchKit provides texts for amounts of data.
import NotchKit

/// One number with its name, as the tab and the picture show it.
struct YearFact: Identifiable, Equatable {
    /// A stable name.
    let id: String
    /// The symbol.
    let systemImage: String
    /// What it is.
    let title: String
    /// How much.
    let value: String

    /// The numbers worth showing: those that aren't zero.
    /// - Parameter totals: A period's sums.
    static func all(for totals: YearTotals) -> [YearFact] {
        // Collected.
        var facts: [YearFact] = []
        // Time at the Mac.
        if totals.appSeconds >= 60 {
            // Hours.
            facts.append(
                YearFact(
                    id: "apps", systemImage: "desktopcomputer",
                    title: String(localized: "Time in apps", bundle: .module), value: time(totals.appSeconds)))
        }
        // Typing.
        if totals.keystrokes > 0 {
            // With separators.
            facts.append(
                YearFact(
                    id: "keys", systemImage: "keyboard", title: String(localized: "Keys pressed", bundle: .module),
                    value: totals.keystrokes.formatted()))
        }
        // Clicking.
        if totals.clicks > 0 {
            // With separators.
            facts.append(
                YearFact(
                    id: "clicks", systemImage: "cursorarrow.click",
                    title: String(localized: "Clicks", bundle: .module), value: totals.clicks.formatted()))
        }
        // Moving.
        if totals.meters >= 1 {
            // Kilometers or miles.
            facts.append(
                YearFact(
                    id: "pointer", systemImage: "cursorarrow.motionlines",
                    title: String(localized: "Pointer travel", bundle: .module), value: distance(totals.meters)))
        }
        // Concentrating.
        if totals.focusMinutes >= 1 {
            // Hours.
            facts.append(
                YearFact(
                    id: "focus", systemImage: "target", title: String(localized: "Focus time", bundle: .module),
                    value: time(totals.focusMinutes * 60)))
        }
        // The network.
        if totals.bytes > 0 {
            // Gigabytes.
            facts.append(
                YearFact(
                    id: "data", systemImage: "arrow.up.arrow.down", title: String(localized: "Data", bundle: .module),
                    value: ReadingText.data(totals.bytes)))
        }
        // Music.
        if totals.songs > 0 {
            // How many.
            facts.append(
                YearFact(
                    id: "songs", systemImage: "music.note",
                    title: String(localized: "Songs identified", bundle: .module), value: totals.songs.formatted()))
        }
        // In this order.
        return facts
    }

    /// A length of time: "42 min" below an hour, whole hours above.
    /// - Parameter seconds: How long.
    static func time(_ seconds: Double) -> String {
        // Minutes while it's short.
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 3600 ? [.minutes] : [.hours]
        // The largest unit is enough here.
        return Duration.seconds(seconds).formatted(.units(allowed: units, width: .abbreviated))
    }

    /// A distance in the user's units.
    /// - Parameter meters: How far.
    static func distance(_ meters: Double) -> String {
        // Kilometers or miles once it's far enough.
        Measurement(value: meters, unit: UnitLength.meters).formatted(
            .measurement(width: .abbreviated, usage: .road))
    }
}

/// An app and how long it was used.
struct YearApp: Identifiable, Equatable {
    /// Its bundle ID.
    let id: String
    /// Its name.
    let name: String
    /// How long.
    let seconds: Double

    /// The most used apps that are still installed.
    /// - Parameters:
    ///   - totals: A period's sums.
    ///   - count: How many.
    ///   - name: Tells an app's name.
    static func top(_ totals: YearTotals, count: Int, name: (String) -> String?) -> [YearApp] {
        // The longest first; the ID decides a tie, so the order never jumps.
        let sorted = totals.apps.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        // Collected.
        var apps: [YearApp] = []
        // From the top.
        for app in sorted where apps.count < count {
            // Names are looked up only until there are enough.
            if let name = name(app.key) { apps.append(YearApp(id: app.key, name: name, seconds: app.value)) }
        }
        // As many as there are.
        return apps
    }
}
