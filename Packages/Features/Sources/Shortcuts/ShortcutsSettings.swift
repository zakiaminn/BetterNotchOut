// Foundation provides JSON coding and UUID.
import Foundation
// NotchKit provides SettingKey.
import NotchKit

/// The Shortcuts tab's settings (HOME-04).
enum ShortcutsSettings {
    /// Only list the shortcuts in this folder; empty lists them all.
    static let folder = SettingKey<String>("shortcuts.folder", default: "")
}

/// The Home controls card's settings (HOME-03).
enum HomeControlsSettings {
    /// The chosen controls, in order, as JSON (`[HomeControl]`).
    static let controls = SettingKey<String>("homecontrols.controls", default: "")
}

/// One button on the Home controls card: a shortcut of the user's (a scene, an accessory) with
/// its own symbol and label. macOS gives apps no HomeKit access, so shortcuts do the work.
struct HomeControl: Codable, Equatable, Identifiable, Sendable {
    /// Stable key, so editing a label keeps the button's place.
    var id: UUID
    /// The shortcut it runs.
    var shortcut: ShortcutInfo
    /// The button's label.
    var title: String
    /// The button's SF Symbol.
    var systemImage: String

    /// Creates a control.
    /// - Parameters:
    ///   - id: Stable key; a new one by default.
    ///   - shortcut: The shortcut it runs.
    ///   - title: The label; the shortcut's name when empty.
    ///   - systemImage: The SF Symbol.
    init(id: UUID = UUID(), shortcut: ShortcutInfo, title: String = "", systemImage: String = "house") {
        // Store the key.
        self.id = id
        // Store the shortcut.
        self.shortcut = shortcut
        // The label, or the shortcut's name.
        self.title = title.isEmpty ? shortcut.name : title
        // Store the symbol.
        self.systemImage = systemImage
    }

    /// The label to show: the user's own, or the shortcut's name when they cleared it.
    var displayTitle: String {
        // Blank labels fall back to the name.
        title.trimmingCharacters(in: .whitespaces).isEmpty ? shortcut.name : title
    }

    /// The symbols offered for controls in Settings.
    static let symbolChoices = [
        // Lights.
        "lightbulb", "lightbulb.fill", "lamp.desk", "lamp.floor",
        // Climate.
        "fan", "thermometer.medium",
        // Doors and windows.
        "lock", "lock.open", "door.garage.closed", "blinds.horizontal.closed",
        // Rooms and scenes.
        "house", "bed.double", "moon", "sun.max", "sparkles", "popcorn",
        // Devices.
        "powerplug", "tv", "speaker.wave.2",
    ]
}

/// Reads and writes the saved list of Home controls.
enum HomeControlsStore {
    /// The controls in a saved JSON string; empty or unreadable text means none.
    /// - Parameter json: The saved text.
    static func decode(_ json: String) -> [HomeControl] {
        // Nothing saved yet.
        guard !json.isEmpty else { return [] }
        // Decode, treating damaged text as an empty list rather than an error.
        return (try? JSONDecoder().decode([HomeControl].self, from: Data(json.utf8))) ?? []
    }

    /// The JSON string to save for some controls.
    /// - Parameter controls: The controls, in order.
    static func encode(_ controls: [HomeControl]) -> String {
        // An empty list saves as nothing.
        guard !controls.isEmpty else { return "" }
        // Stable key order keeps the saved text tidy.
        let encoder = JSONEncoder()
        // Sorted keys.
        encoder.outputFormatting = [.sortedKeys]
        // Encoding plain strings and UUIDs can't fail; fall back to nothing just in case.
        guard let data = try? encoder.encode(controls) else { return "" }
        // UTF-8 text.
        return String(decoding: data, as: UTF8.self)
    }
}

/// Reordering for the lists edited in Settings.
extension Array where Element: Identifiable {
    /// A copy with one element moved up (negative offset) or down (positive), kept inside the list.
    /// - Parameters:
    ///   - id: The element to move.
    ///   - offset: How many places to move it.
    func moving(_ id: Element.ID, by offset: Int) -> [Element] {
        // Where it is now.
        guard let index = firstIndex(where: { $0.id == id }) else { return self }
        // Where it goes, never past either end.
        let target = Swift.min(Swift.max(index + offset, 0), count - 1)
        // Already there.
        guard target != index else { return self }
        // A copy to change.
        var copy = self
        // Take it out.
        let element = copy.remove(at: index)
        // Put it back at its new place.
        copy.insert(element, at: target)
        // Done.
        return copy
    }
}
