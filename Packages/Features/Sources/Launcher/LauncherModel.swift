// CoreGraphics provides points.
import CoreGraphics
// Foundation checks which apps exist.
import Foundation
// NotchKit provides saved commands and settings.
import NotchKit
// Observation redraws the wheel.
import Observation

/// The launcher's settings (INP-06).
enum LauncherSettings {
    /// What's pinned, in order, as JSON (`[SavedCommand]`); empty means the starting apps.
    static let items = SettingKey<String>("launcher.items", default: "")
}

/// What's pinned.
enum LauncherItems {
    /// The most that fit on the wheel; the tab shows them all.
    static let wheelLimit = 8
    /// The apps most people open, to start with.
    private static let usual = [
        "/Applications/Safari.app", "/System/Applications/Mail.app", "/System/Applications/Calendar.app",
        "/System/Applications/Notes.app", "/System/Applications/Messages.app", "/System/Applications/Music.app",
        "/System/Applications/Photos.app", "/System/Applications/System Settings.app",
    ]

    /// The starting apps that are on this Mac.
    static let initial: [SavedCommand] = usual.filter { FileManager.default.fileExists(atPath: $0) }.map { path in
        // Finder's name, in the user's language.
        let name = FileManager.default.displayName(atPath: path)
        // Without the extension.
        return SavedCommand(
            app: InstalledApp(name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name, path: path))
    }

    /// What's pinned now.
    /// - Parameter text: The stored text.
    static func current(_ text: String) -> [SavedCommand] {
        // The user's, or the starting ones.
        StoredList.decode(SavedCommand.self, from: text) ?? initial
    }
}

/// Where things are on the wheel. Pure, so it's unit-tested.
enum WheelGeometry {
    /// The wheel's width and height.
    static let diameter: CGFloat = 280
    /// How far from the middle the icons are.
    static let iconRadius: CGFloat = 100
    /// How close to the middle means "none of them".
    static let deadZone: CGFloat = 40
    /// How far the pointer moves before it counts as pointing.
    static let threshold: CGFloat = 8

    /// The slot the pointer points at: the first at the top, then clockwise.
    /// - Parameters:
    ///   - point: The pointer, y up.
    ///   - center: The wheel's middle, y up.
    ///   - count: How many slots there are.
    /// - Returns: The slot, or nil near the middle. Far outside the wheel still counts, so a quick
    ///   flick is enough.
    static func slot(at point: CGPoint, center: CGPoint, count: Int) -> Int? {
        // Sideways.
        let dx = point.x - center.x
        // Up.
        let dy = point.y - center.y
        // Something to point at, and away from the middle.
        guard count > 0, hypot(dx, dy) > deadZone else { return nil }
        // Clockwise from the top, as a part of a turn.
        let turn = atan2(dx, dy) / (2 * .pi)
        // The nearest slot.
        let index = Int((turn * CGFloat(count)).rounded())
        // Around the end.
        return ((index % count) + count) % count
    }

    /// Where a slot's icon goes, from the middle, y down as views draw.
    /// - Parameters:
    ///   - index: The slot.
    ///   - count: How many there are.
    static func offset(of index: Int, count: Int) -> CGSize {
        // Clockwise from the top.
        let angle = CGFloat(index) / CGFloat(max(count, 1)) * 2 * .pi
        // On the circle.
        return CGSize(width: sin(angle) * iconRadius, height: -cos(angle) * iconRadius)
    }

    /// Where the wheel's middle goes: on the pointer, but never off the screen.
    /// - Parameters:
    ///   - pointer: The pointer.
    ///   - screen: The screen's usable area.
    static func center(for pointer: CGPoint, in screen: CGRect) -> CGPoint {
        // Room for the whole wheel.
        let inner = screen.insetBy(dx: diameter / 2, dy: diameter / 2)
        // A screen smaller than the wheel: its middle.
        guard inner.width > 0, inner.height > 0 else { return CGPoint(x: screen.midX, y: screen.midY) }
        // As close as fits.
        return CGPoint(
            x: min(max(pointer.x, inner.minX), inner.maxX), y: min(max(pointer.y, inner.minY), inner.maxY))
    }
}

/// What the wheel and the tab show.
@MainActor
@Observable
final class LauncherModel {
    /// Everything pinned.
    var items: [SavedCommand] = []
    /// The slot pointed at.
    var selection: Int?
    /// Runs one; set by the feature.
    @ObservationIgnored var run: @MainActor (SavedCommand) -> Void = { _ in }

    /// What's on the wheel.
    var wheel: [SavedCommand] {
        // As many as fit.
        Array(items.prefix(LauncherItems.wheelLimit))
    }
}
