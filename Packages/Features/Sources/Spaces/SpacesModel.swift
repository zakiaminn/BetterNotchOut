// Foundation trims the names.
import Foundation
// NotchKit provides the settings.
import NotchKit
// Observation redraws the tab.
import Observation
// SystemBridge describes the Spaces and the system's shortcuts.
import SystemBridge

/// The Spaces settings (WIN-05).
enum SpacesSettings {
    /// The desktops' names as JSON (`[SpaceName]`).
    static let names = SettingKey<String>("spaces.names", default: "")
    /// Say which desktop it is after switching.
    static let announces = SettingKey<Bool>("spaces.announces", default: true)
}

/// A desktop's name, kept by its permanent ID so it survives restarts and reordering.
struct SpaceName: Codable, Equatable, Sendable {
    /// The desktop's permanent ID.
    var id: String
    /// What the user calls it.
    var name: String
}

/// One desktop as the tab shows it.
struct DesktopEntry: Identifiable, Equatable, Sendable {
    /// Its permanent ID.
    let id: String
    /// Its number in Mission Control, from 1 and counted across displays; nil for a full-screen app.
    let number: Int?
    /// The user's name for it; empty when it has none.
    let name: String
    /// Whether it's on screen.
    let isCurrent: Bool
    /// Its display's place in the list.
    let display: Int
    /// Its place among its display's Spaces, full-screen apps included.
    let position: Int

    /// What to call it.
    var title: String {
        // The user's name wins.
        guard name.isEmpty else { return name }
        // Numbered like Mission Control.
        guard let number else { return String(localized: "Full-Screen App", bundle: .module) }
        // "Desktop 2".
        return String(localized: "Desktop \(number)", bundle: .module)
    }
}

/// Turns the window server's list into entries. Pure, so it's unit-tested.
enum DesktopList {
    /// The first desktop may have no permanent ID; there's only ever one like it per display.
    static let unnamed = "first"

    /// Every Space, display by display.
    /// - Parameters:
    ///   - displays: The window server's list.
    ///   - names: The user's names by permanent ID.
    static func entries(from displays: [DisplaySpaces], names: [String: String]) -> [DesktopEntry] {
        // Counted across displays, like Mission Control does.
        var number = 0
        // Each display.
        return displays.enumerated().flatMap { displayIndex, display in
            // Each Space.
            display.spaces.enumerated().map { position, space in
                // Only desktops have numbers.
                if !space.isFullScreen { number += 1 }
                // Its permanent ID.
                let id = space.uuid.isEmpty ? "\(unnamed).\(displayIndex)" : space.uuid
                // Described.
                return DesktopEntry(
                    id: id, number: space.isFullScreen ? nil : number, name: names[id] ?? "",
                    isCurrent: space.id == display.current, display: displayIndex, position: position)
            }
        }
    }

    /// The names in a setting, by permanent ID.
    /// - Parameter text: The stored text.
    static func names(from text: String) -> [String: String] {
        // The last one wins if an ID appears twice.
        Dictionary(
            (StoredList.decode(SpaceName.self, from: text) ?? []).map { ($0.id, $0.name) },
            uniquingKeysWith: { _, last in last })
    }

    /// The setting's text with one desktop renamed; an empty name forgets it.
    /// - Parameters:
    ///   - id: The desktop's permanent ID.
    ///   - name: Its new name.
    ///   - text: The stored text.
    static func renaming(_ id: String, to name: String, in text: String) -> String {
        // Without spaces around it.
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // The others.
        var names = (StoredList.decode(SpaceName.self, from: text) ?? []).filter { $0.id != id }
        // This one, if it has a name.
        if !trimmed.isEmpty { names.append(SpaceName(id: id, name: trimmed)) }
        // Nothing to keep.
        return names.isEmpty ? "" : StoredList.encode(names)
    }
}

/// How to get to a desktop with the shortcuts the system has.
enum SpaceRoute: Equatable, Sendable {
    /// Already there.
    case arrived
    /// Press this, this many times.
    case press(KeyCombination, times: Int)
    /// The system has no shortcut that gets there.
    case unreachable

    /// Finds the shortest way. Pure, so it's unit-tested.
    ///
    /// The numbered shortcut goes straight there. The arrow shortcuts move one Space at a time on
    /// the display with the pointer, so they're used only for that display.
    /// - Parameters:
    ///   - target: Where to go.
    ///   - entries: Every Space.
    ///   - shortcuts: The system's shortcuts.
    ///   - activeDisplay: The display with the pointer, by its place in the list.
    static func to(
        _ target: DesktopEntry, in entries: [DesktopEntry], shortcuts: DesktopShortcuts, activeDisplay: Int
    ) -> SpaceRoute {
        // Already on screen.
        guard !target.isCurrent else { return .arrived }
        // Straight there.
        if let number = target.number, let direct = shortcuts.direct[number] { return .press(direct, times: 1) }
        // Step by step, on the display the arrows act on.
        guard target.display == activeDisplay,
            let current = entries.first(where: { $0.display == target.display && $0.isCurrent })
        else { return .unreachable }
        // How many steps, and which way.
        let steps = target.position - current.position
        // The arrow for that way, if it's turned on.
        guard let arrow = steps > 0 ? shortcuts.next : shortcuts.previous else { return .unreachable }
        // Pressed that often.
        return .press(arrow, times: abs(steps))
    }
}

/// What the Spaces tab shows.
@MainActor
@Observable
final class SpacesModel {
    /// Every Space, display by display.
    var entries: [DesktopEntry] = []
    /// Whether the Spaces can be read on this macOS.
    var isAvailable = true
    /// Whether keys may be pressed for the user (Accessibility).
    var canSwitch = false
    /// The desktop whose name is being edited.
    var editing: String?
    /// Goes to a desktop; set by the feature.
    @ObservationIgnored var go: @MainActor (DesktopEntry) -> Void = { _ in }
    /// Renames a desktop; set by the feature.
    @ObservationIgnored var rename: @MainActor (DesktopEntry, String) -> Void = { _, _ in }
    /// Reads the Spaces again; set by the feature.
    @ObservationIgnored var refresh: @MainActor () -> Void = {}
}
