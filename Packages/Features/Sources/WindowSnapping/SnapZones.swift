// CoreGraphics provides the rectangles.
import CoreGraphics
// Foundation provides Codable's coders and UUID.
import Foundation
// NotchKit stores the list in a setting.
import NotchKit

/// A part of the screen a window can fill, as fractions of the usable area (WIN-01).
struct SnapZone: Codable, Equatable, Identifiable, Sendable {
    /// Stable key: a fixed word for built-in zones, "custom-" and a UUID for the user's own.
    var id: String
    /// The user's name for it; empty for built-in zones, which are named by ID.
    var name: String = ""
    /// The left edge, 0…1.
    var x: Double
    /// The top edge, 0…1.
    var y: Double
    /// The width, 0…1.
    var width: Double
    /// The height, 0…1.
    var height: Double
    /// Whether it has a tile.
    var isShown: Bool = true

    /// Whether the user added it.
    var isCustom: Bool {
        // Marked by the prefix.
        id.hasPrefix(SnapZones.customPrefix)
    }

    /// The same zone kept inside the screen and no thinner than a tenth of it.
    var clamped: SnapZone {
        // A copy to change.
        var zone = self
        // Wide enough to be useful.
        zone.width = min(max(width, SnapZones.smallest), 1)
        // Tall enough.
        zone.height = min(max(height, SnapZones.smallest), 1)
        // Not off the right edge.
        zone.x = min(max(x, 0), 1 - zone.width)
        // Not off the bottom.
        zone.y = min(max(y, 0), 1 - zone.height)
        // In range.
        return zone
    }
}

/// The zones that come with the app and the rules for editing them.
enum SnapZones {
    /// The prefix of the user's own zones.
    static let customPrefix = "custom-"
    /// The smallest width or height a zone may have.
    static let smallest = 0.1
    /// The whole screen's ID.
    static let full = "full"
    /// The left half's ID.
    static let leftHalf = "leftHalf"
    /// The right half's ID.
    static let rightHalf = "rightHalf"

    /// Halves, quarters, thirds and the full screen; top and bottom halves and two-thirds start
    /// without a tile to keep the grid small, but their commands work.
    static let builtIn: [SnapZone] = [
        // Everything.
        SnapZone(id: full, x: 0, y: 0, width: 1, height: 1),
        // Halves side by side.
        SnapZone(id: leftHalf, x: 0, y: 0, width: 0.5, height: 1),
        // The other one.
        SnapZone(id: rightHalf, x: 0.5, y: 0, width: 0.5, height: 1),
        // Thirds.
        SnapZone(id: "leftThird", x: 0, y: 0, width: 1.0 / 3, height: 1),
        // The middle.
        SnapZone(id: "centerThird", x: 1.0 / 3, y: 0, width: 1.0 / 3, height: 1),
        // The last.
        SnapZone(id: "rightThird", x: 2.0 / 3, y: 0, width: 1.0 / 3, height: 1),
        // Quarters.
        SnapZone(id: "topLeft", x: 0, y: 0, width: 0.5, height: 0.5),
        // Top right.
        SnapZone(id: "topRight", x: 0.5, y: 0, width: 0.5, height: 0.5),
        // Bottom left.
        SnapZone(id: "bottomLeft", x: 0, y: 0.5, width: 0.5, height: 0.5),
        // Bottom right.
        SnapZone(id: "bottomRight", x: 0.5, y: 0.5, width: 0.5, height: 0.5),
        // Halves on top of each other.
        SnapZone(id: "topHalf", x: 0, y: 0, width: 1, height: 0.5, isShown: false),
        // The other one.
        SnapZone(id: "bottomHalf", x: 0, y: 0.5, width: 1, height: 0.5, isShown: false),
        // Two thirds, to pair with a third.
        SnapZone(id: "leftTwoThirds", x: 0, y: 0, width: 2.0 / 3, height: 1, isShown: false),
        // On the other side.
        SnapZone(id: "rightTwoThirds", x: 1.0 / 3, y: 0, width: 2.0 / 3, height: 1, isShown: false),
    ]

    /// The zones in a setting: the user's list, or the built-in ones when there is none. Built-in
    /// zones added by a later version are appended, so an edited list never misses one.
    /// - Parameter text: The stored text.
    static func decode(_ text: String) -> [SnapZone] {
        // No edits yet.
        guard let stored = StoredList.decode(SnapZone.self, from: text) else { return builtIn }
        // The IDs already there.
        let known = Set(stored.map(\.id))
        // The user's order, then anything new.
        return stored.map(\.clamped) + builtIn.filter { !known.contains($0.id) }
    }

    /// The text to store for a list; the untouched built-in list is stored as nothing.
    /// - Parameter zones: The list.
    static func encode(_ zones: [SnapZone]) -> String {
        // Back to the start.
        zones == builtIn ? "" : StoredList.encode(zones)
    }

    /// A new zone of the user's own, in the middle of the screen.
    static func custom() -> SnapZone {
        // Half the screen each way.
        SnapZone(
            id: customPrefix + UUID().uuidString, name: String(localized: "My Zone", bundle: .module), x: 0.25, y: 0.25,
            width: 0.5, height: 0.5)
    }

    /// What a zone is called.
    /// - Parameter zone: The zone.
    static func title(of zone: SnapZone) -> String {
        // The user's name wins.
        guard zone.name.isEmpty else { return zone.name }
        // Built-in names, localized.
        return switch zone.id {
        // Everything.
        case full: String(localized: "Full Screen", bundle: .module)
        // Halves.
        case leftHalf: String(localized: "Left Half", bundle: .module)
        case rightHalf: String(localized: "Right Half", bundle: .module)
        case "topHalf": String(localized: "Top Half", bundle: .module)
        case "bottomHalf": String(localized: "Bottom Half", bundle: .module)
        // Thirds.
        case "leftThird": String(localized: "Left Third", bundle: .module)
        case "centerThird": String(localized: "Center Third", bundle: .module)
        case "rightThird": String(localized: "Right Third", bundle: .module)
        // Two thirds.
        case "leftTwoThirds": String(localized: "Left Two Thirds", bundle: .module)
        case "rightTwoThirds": String(localized: "Right Two Thirds", bundle: .module)
        // Quarters.
        case "topLeft": String(localized: "Top Left", bundle: .module)
        case "topRight": String(localized: "Top Right", bundle: .module)
        case "bottomLeft": String(localized: "Bottom Left", bundle: .module)
        case "bottomRight": String(localized: "Bottom Right", bundle: .module)
        // An unnamed zone of the user's.
        default: String(localized: "Zone", bundle: .module)
        }
    }
}

/// Turns zones into window frames. Pure, so it's unit-tested.
enum SnapGeometry {
    /// Two edges this close count as touching.
    private static let edge = 0.001

    /// The frame a zone means on a screen.
    /// - Parameters:
    ///   - zone: The zone.
    ///   - visible: The screen's usable area.
    ///   - gap: The space around and between windows, in points.
    static func frame(of zone: SnapZone, in visible: CGRect, gap: CGFloat) -> CGRect {
        // Half the gap on every side of the screen…
        let area = visible.insetBy(dx: gap / 2, dy: gap / 2)
        // Each edge is rounded on its own, so neighbours share it exactly and never overlap.
        let left = (area.minX + area.width * zone.x).rounded()
        // The right edge.
        let right = (area.minX + area.width * (zone.x + zone.width)).rounded()
        // The top edge.
        let top = (area.minY + area.height * zone.y).rounded()
        // The bottom edge.
        let bottom = (area.minY + area.height * (zone.y + zone.height)).rounded()
        // …and the other half around each window adds up to a full gap everywhere.
        return CGRect(x: left, y: top, width: right - left, height: bottom - top).insetBy(dx: gap / 2, dy: gap / 2)
    }

    /// Where to put a window that didn't take the size it was given: against the screen edges its
    /// zone touches, centered on axes where it touches both or neither, and always on screen.
    /// - Parameters:
    ///   - size: The size the app settled on.
    ///   - zone: The zone.
    ///   - target: The zone's frame.
    ///   - visible: The screen's usable area.
    static func anchored(_ size: CGSize, to zone: SnapZone, target: CGRect, in visible: CGRect) -> CGPoint {
        // Across.
        let x = anchor(
            length: size.width, low: target.minX, high: target.maxX, touchesLow: zone.x <= edge,
            touchesHigh: zone.x + zone.width >= 1 - edge, limits: visible.minX...visible.maxX)
        // Down.
        let y = anchor(
            length: size.height, low: target.minY, high: target.maxY, touchesLow: zone.y <= edge,
            touchesHigh: zone.y + zone.height >= 1 - edge, limits: visible.minY...visible.maxY)
        // The corner.
        return CGPoint(x: x.rounded(), y: y.rounded())
    }

    /// Places a length along one axis.
    /// - Parameters:
    ///   - length: The window's length.
    ///   - low: The target's low edge.
    ///   - high: The target's high edge.
    ///   - touchesLow: Whether the zone touches the screen's low edge.
    ///   - touchesHigh: Whether it touches the high edge.
    ///   - limits: The screen's edges.
    private static func anchor(
        length: CGFloat, low: CGFloat, high: CGFloat, touchesLow: Bool, touchesHigh: Bool,
        limits: ClosedRange<CGFloat>
    ) -> CGFloat {
        // Against one side, or centered in the zone.
        let place: CGFloat =
            switch (touchesLow, touchesHigh) {
            // The low side.
            case (true, false): low
            // The high side.
            case (false, true): high - length
            // Both or neither.
            default: (low + high - length) / 2
            }
        // On screen; a window longer than the screen keeps its title bar reachable.
        return max(limits.lowerBound, min(place, limits.upperBound - length))
    }
}
